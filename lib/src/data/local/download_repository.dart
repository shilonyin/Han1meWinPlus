import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;
import '../../core/app_notifications.dart';
import '../../core/settings.dart';
import '../../core/platform_paths.dart';
import '../../core/platform_service.dart';
import '../../data/han1me_repository.dart';
import '../remote/cdn_host_rewriter.dart';
import '../remote/han1me_http_client.dart';
import '../../domain/models/download.dart';
import '../../domain/models/video.dart';
import '../../features/settings/settings_controller.dart';
import 'download_recovery.dart';

class DownloadState {
  const DownloadState({this.groups = const [DownloadGroup(id: 'default', name: 'Cached', createdAt: 0)], this.tasks = const []});

  final List<DownloadGroup> groups;
  final List<DownloadTask> tasks;

  Map<String, dynamic> toJson() => {'groups': groups.map((item) => item.toJson()).toList(), 'tasks': tasks.map((item) => item.toJson()).toList()};

  factory DownloadState.fromJson(Map<String, dynamic> json) {
    final groups = ((json['groups'] as List?) ?? const []).whereType<Map>().map((item) => DownloadGroup.fromJson(Map<String, dynamic>.from(item))).where((group) => group.id.isNotEmpty).toList();
    final normalizedGroups = groups.any((group) => group.id == 'default') ? groups : [const DownloadGroup(id: 'default', name: 'Cached', createdAt: 0), ...groups];
    final groupIds = normalizedGroups.map((group) => group.id).toSet();
    final tasks = ((json['tasks'] as List?) ?? const [])
        .whereType<Map>()
        .map((item) => DownloadTask.fromJson(Map<String, dynamic>.from(item)))
        .map((task) => task.copyWith(groupIds: task.groupIds.where(groupIds.contains).toSet(), updatedAt: task.updatedAt))
        .toList();
    return DownloadState(groups: normalizedGroups, tasks: tasks);
  }
}

final downloadProvider = AsyncNotifierProvider<DownloadController, DownloadState>(DownloadController.new);

final downloadDioProvider = Provider<Dio>((ref) {
  final http = ref.watch(han1meHttpClientProvider);
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 30),
    ),
  );
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) async {
        final rawUrl = options.uri.toString();
        final rewritten = CdnHostRewriter.rewriteUrl(rawUrl);
        if (rewritten != rawUrl) {
          options.path = rewritten;
          options.queryParameters = const {};
        }
        if (Han1meHttpClient.shouldQueryWebViewCookies(rawUrl)) {
          final cookie = await http.webViewCookies(rawUrl);
          if (cookie.isNotEmpty) {
            options.headers[HttpHeaders.cookieHeader] = cookie;
          }
        }
        options.headers[HttpHeaders.userAgentHeader] =
            Han1meHttpClient.userAgentFor(options.uri.host);
        handler.next(options);
      },
    ),
  );
  return dio;
});

class DownloadProgressWriteThrottle {
  static const interval = Duration(seconds: 2);
  DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);

  bool shouldPersist(DateTime now) {
    if (now.difference(_last) < interval) return false;
    _last = now;
    return true;
  }
}

class DownloadController extends AsyncNotifier<DownloadState> {
  late Directory _root;
  final _running = <String>{};
  final _jobs = <String, ({VideoDetail detail, VideoSource source})>{};

  /// 被用户暂停的任务。
  ///
  /// 单放一份集合而不是只看 `DownloadStatus.paused`：正在跑的那条流要能**立刻**收到
  /// 信号停下来，而它每写一个分片都会覆盖一次状态，光靠状态字段判断会来不及。
  final _paused = <String>{};

  /// 被用户删除的任务：正在跑的流读到此标记立即中止且不回写状态。
  final _cancelled = <String>{};
  final _cancelTokens = <String, CancelToken>{};
  final _runningFutures = <String, Future<void>>{};
  Future<void> _writeQueue = Future<void>.value();
  final _progressWriteThrottle = DownloadProgressWriteThrottle();

  /// 容器是否已销毁。定时器与下载完成的回调可能在销毁之后才轮到执行，
  /// 那时再 read provider 会抛「container already disposed」。
  var _disposed = false;

  @override
  Future<DownloadState> build() async {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    // 先把设置读完、再注册监听。顺序反了会有一个启动竞态：设置从「加载中」变「完成」时
    // 监听回调触发 `invalidateSelf`，把还没完成的 build 推倒重来，等待它的一方就悬空了
    // （issue #20 的排查中实测复现）。先 await 再 listen，注册时设置已经是完成态，不会触发。
    final settings = await ref.read(settingsProvider.future);
    ref.listen<AsyncValue<AppSettings>>(settingsProvider, (previous, next) {
      if (previous?.valueOrNull?.downloadPath != next.valueOrNull?.downloadPath) {
        ref.invalidateSelf();
      } else {
        scheduleForTest();
      }
    });
    _root = Directory(await normalizeDownloadPath(settings.downloadPath));
    await _root.create(recursive: true);
    final file = File(path.join(_root.path, 'download_store.json'));
    try {
      // 空文件（或只剩空白的文件）**不能**当成"没有缓存"。
      //
      // 它几乎总是"上次写到一半被打断"的产物：`writeAsString` 不是原子的，会先把
      // 文件截断到 0 再写内容，进程在此时被杀（强杀、断电、卸载）就留下一个 0 字节
      // 文件。旧代码把它当空状态返回，随后任何一次保存都会把空状态覆盖回磁盘 ——
      // 用户所有已下载的索引就此静默消失（视频文件其实还在磁盘上）。
      // 这里直接抛错走 catch 分支，让调用方知道"读坏了"，而不是"没有数据"。
      final stored = await _readStoredState(file);
      final loaded = stored.state;
      if (stored.source.path != file.path) {
        await _writeSnapshot(file, loaded);
      }
      final tasks = loaded.tasks.map((task) {
        if (task.status == DownloadStatus.completed) return task;
        // 上次退出前手动暂停的，重启后保持暂停，不要擅自开始。
        if (task.status == DownloadStatus.paused) {
          _paused.add(task.id);
          return task;
        }
        if (task.sourceUrl?.isEmpty != false) return task.copyWith(status: DownloadStatus.failed, errorMessage: 'Download interrupted');
        _jobs[task.id] = (
          detail: VideoDetail(id: task.videoCode, title: task.title, coverUrl: task.coverUrl, sources: const [], tags: const [], playlist: const [], related: const []),
          source: VideoSource(quality: task.quality, url: task.sourceUrl!),
        );
        return task.copyWith(status: DownloadStatus.queued, clearError: true);
      }).toList();
      final restored = DownloadState(groups: loaded.groups, tasks: tasks);
      // 走可覆盖入口：测试里把调度换成空操作，不真的去下载。
      Timer.run(scheduleForTest);
      return restored;
    } catch (_) {
      // 读失败时**先**把坏文件挪走留证，再返回空状态。
      // 这样万一还是走到了"用空状态覆盖"的路径，至少原文件还在，能人工恢复。
      // 只对"非空但解析失败/空文件"这么做；文件本就不存在（首次启动）不必留证。
      try {
        if (await file.exists() && await file.length() > 0) {
          final salvage = File('${file.path}.corrupt');
          if (await salvage.exists()) await salvage.delete();
          await file.rename(salvage.path);
        }
      } catch (_) {}
      final recovered = await recoverDownloadStateFromFiles(_root);
      if (recovered.tasks.isNotEmpty) {
        await _writeSnapshot(file, recovered);
        return recovered;
      }
      return const DownloadState();
    }
  }

  /// 原子保存，并把整段「读-改-写」串行化。
  ///
  /// 之前的写法是每个方法先 `state.value` 读一份、基于它算新状态、再把**整个状态**交给写队列。
  /// 队列只保证了「写文件」不交错，保证不了「读」看到的是上一个写的结果：两个任务同时更新时
  /// 都读到同一份旧状态，后写的把先写的整个覆盖掉 —— 表现就是进度回退、批量加任务时丢任务
  /// （多线程缓存时尤其明显，见 issue #20）。
  ///
  /// 这里把「读」也挪到同一条时间线上：[mutate] 每次都基于**此刻**内存里的状态往前推，
  /// 而内存状态只在这里改、改完立刻生效，所以两个并发更新一定是一前一后叠加，不会互相覆盖。
  /// [persist] 为假时只更新内存不落盘（进度节流用）；下一次落盘写的仍是此刻最新的状态。
  ///
  /// **必须**写临时文件再 `rename` 替换：直接 `writeAsString` 会先把目标文件截断到
  /// 0 再写内容，如果进程正好在写入过程中被杀（用户强杀 / 安装程序 /CLOSEAPPLICATIONS
  /// /断电），磁盘上就只剩一个 0 字节文件 —— 下次启动读不出内容，用户的下载索引
  /// 会被静默清空。同一目录内的 rename 是原子的，替换要么完整成功要么完全不动。
  Future<void> _mutate(DownloadState Function(DownloadState current) mutate, {bool persist = true}) {
    // 内存状态同步前进，界面不必等磁盘。
    state = AsyncData(mutate(state.value ?? const DownloadState()));
    if (!persist) return Future<void>.value();
    final file = File(path.join(_root.path, 'download_store.json'));
    _writeQueue = _writeQueue.catchError((_) {}).then((_) async {
      // 轮到自己时写**此刻**的状态：排队期间又发生的更新（含只进内存的进度）一并带上，
      // 不会用排队时的旧快照盖掉它们。
      final temporary = File('${file.path}.tmp');
      await temporary.writeAsString(jsonEncode((state.value ?? const DownloadState()).toJson()), flush: true);
      if (await file.exists()) await file.copy('${file.path}.bak');
      await temporary.rename(file.path);
    });
    return _writeQueue;
  }

  Future<void> _writeSnapshot(File file, DownloadState value) async {
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(jsonEncode(value.toJson()), flush: true);
    if (await file.exists()) await file.copy('${file.path}.bak');
    await temporary.rename(file.path);
  }

  Future<({DownloadState state, File source})> _readStoredState(File file) async {
    Object? lastError;
    final primaryExists = await file.exists();
    // 只有主索引存在却损坏/截断时才回退 `.bak`；用户主动删除 `download_store.json`
    // （主文件缺失且无残留 `.tmp`）时应走磁盘重建，避免旧 `.bak` 复活不想要的队列状态。
    final candidates = <File>[
      if (primaryExists) file,
      File('${file.path}.tmp'),
      if (primaryExists) File('${file.path}.bak'),
    ];
    for (final candidate in candidates) {
      try {
        if (!await candidate.exists()) continue;
        final raw = await candidate.readAsString();
        if (raw.trim().isEmpty) {
          throw const FormatException('download_store.json is empty (truncated write?)');
        }
        return (
          state: DownloadState.fromJson(jsonDecode(raw) as Map<String, dynamic>),
          source: candidate,
        );
      } catch (error) {
        lastError = error;
      }
    }
    throw lastError ?? const FileSystemException('download_store.json not found');
  }

  /// 用整份状态替换（设置页的导入等）。同样走这条线。
  Future<void> _save(DownloadState value) => _mutate((_) => value);

  Future<String?> addGroup(String name, DownloadGroupSort sort) async {
    final text = name.trim();
    if (text.isEmpty) return null;
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    var created = false;
    await _mutate((current) {
      if (current.groups.any((group) => group.name == text)) return current;
      created = true;
      return DownloadState(
        groups: [...current.groups, DownloadGroup(id: id, name: text, createdAt: DateTime.now().millisecondsSinceEpoch, sort: sort)],
        tasks: current.tasks,
      );
    });
    return created ? id : null;
  }

  Future<void> updateGroup(String id, String name, DownloadGroupSort sort) async {
    final text = name.trim();
    await _mutate((current) {
      if (text.isEmpty || current.groups.any((group) => group.id != id && group.name == text)) return current;
      return DownloadState(groups: current.groups.map((group) => group.id == id ? group.copyWith(name: text, sort: sort) : group).toList(), tasks: current.tasks);
    });
  }

  Future<void> deleteGroup(String id) async {
    if (id == 'default') return;
    await _mutate((current) {
      final tasks = current.tasks.map((task) => task.groupIds.contains(id) ? task.copyWith(groupIds: {...task.groupIds}..remove(id)) : task).toList();
      return DownloadState(groups: current.groups.where((group) => group.id != id).toList(), tasks: tasks);
    });
  }

  /// 把 [sourceIds] 里的任务全部并进 [targetId]，然后删掉这些源分组。
  ///
  /// 与「删组」不同：删组会把任务退成未分组，合并是把它们**搬过去**，
  /// 所以走同一套 [_mutate]，和并发下载的进度更新排队、不互相覆盖。
  Future<void> mergeGroups(Set<String> sourceIds, String targetId) async {
    final sources = sourceIds.where((id) => id != 'default' && id != targetId).toSet();
    if (sources.isEmpty || targetId == 'default') return;
    await _mutate((current) {
      if (!current.groups.any((group) => group.id == targetId)) return current;
      final tasks = current.tasks.map((task) {
        if (task.groupIds.isEmpty || !task.groupIds.any(sources.contains)) return task;
        // 目标组已在里面就不重复加；源组标签一并摘掉。
        return task.copyWith(groupIds: {...task.groupIds.where((id) => !sources.contains(id)), targetId});
      }).toList();
      return DownloadState(
        groups: current.groups.where((group) => !sources.contains(group.id)).toList(),
        tasks: tasks,
      );
    });
  }

  Future<void> deleteTasks(Set<String> ids) async {
    if (ids.isEmpty) return;
    _cancelled.addAll(ids);
    _paused.removeAll(ids);
    for (final id in ids) {
      _cancelTokens[id]?.cancel('deleted');
    }
    // 先把任务从状态里摘掉（走队列，和进度更新排队、不互相覆盖），再等正在写的流关闭句柄。
    await _mutate((current) => DownloadState(groups: current.groups, tasks: current.tasks.where((task) => !ids.contains(task.id)).toList()));
    final pending = <Future<void>>[
      for (final id in ids)
        if (_runningFutures[id] case final future?) future.catchError((_) {}),
    ];
    if (pending.isNotEmpty) {
      await Future.wait(pending);
    }
    for (final code in ids) {
      _jobs.remove(code);
      final directory = Directory(path.join(_root.path, code));
      if (await directory.exists()) {
        try {
          await directory.delete(recursive: true);
        } catch (_) {}
      }
    }
    _cancelled.removeAll(ids);
  }

  /// 移动时仅摘掉用户打开的分组，保留同一视频在其他专题里的归属。
  Future<void> moveTasks(Set<String> ids, String targetId, {String? fromGroup}) async {
    if (ids.isEmpty || targetId == 'default' || targetId == fromGroup) return;
    await _mutate((current) {
      if (!current.groups.any((group) => group.id == targetId)) return current;
      return DownloadState(
        groups: current.groups,
        tasks: current.tasks.map((task) {
          if (!ids.contains(task.id)) return task;
          if (fromGroup != null && fromGroup != 'default' && !task.groupIds.contains(fromGroup)) return task;
          return task.copyWith(groupIds: {...task.groupIds.where((id) => id != fromGroup), targetId});
        }).toList(),
      );
    });
  }

  Future<void> setTaskGroups(Set<String> ids, Set<String> groupIds) async {
    await _mutate((current) {
      final valid = groupIds.where((id) => id != 'default' && current.groups.any((group) => group.id == id)).toSet();
      return DownloadState(groups: current.groups, tasks: current.tasks.map((task) => ids.contains(task.id) ? task.copyWith(groupIds: valid) : task).toList());
    });
  }

  Future<void> replace(DownloadState value) => _save(value);

  /// 自动分组：同名组直接复用，否则新建，返回可传给 [create] 的 groupId。
  /// 名称为空或建组失败时回退到默认分组。
  Future<String> resolveAutoGroup(String name, DownloadGroupSort sort) async {
    final text = name.trim();
    if (text.isEmpty) return 'default';
    final current = state.value ?? const DownloadState();
    final existing = current.groups.where((group) => group.name == text).firstOrNull;
    if (existing != null) return existing.id;
    return await addGroup(text, sort) ?? 'default';
  }

  /// 把同系列中**仍留在默认分组**的已下载影片归入目标组。
  /// 用户手动分过组（groupIds 非空）的一律不动，避免覆盖用户意图。
  Future<int> adoptSeriesTasks(Iterable<String> videoCodes, String groupId) async {
    if (groupId == 'default') return 0;
    final codes = videoCodes.toSet();
    var count = 0;
    await _mutate((current) {
      final ids = current.tasks.where((task) => codes.contains(task.videoCode) && task.groupIds.isEmpty).map((task) => task.id).toSet();
      if (ids.isEmpty) return current;
      count = ids.length;
      return DownloadState(groups: current.groups, tasks: current.tasks.map((task) => ids.contains(task.id) ? task.copyWith(groupIds: {groupId}) : task).toList());
    });
    return count;
  }

  /// 加一个缓存任务。同一影片重复加时替换掉旧的那条，不会出现两条。
  ///
  /// 批量选集时这里会被连续调用多次，必须走 [_mutate]：以前是「读快照 → 加一条 → 写回」，
  /// 第二次读的快照里还没有第一次加的那条，写回就把它冲掉了 —— 表现为「只加进去一部分集数」。
  Future<void> create(VideoDetail detail, VideoSource source, String groupId) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final task = DownloadTask(
      id: detail.id,
      videoCode: detail.id,
      title: detail.title,
      coverUrl: detail.coverUrl,
      duration: detail.duration,
      views: detail.views,
      rating: detail.rating,
      uploadTime: detail.uploadDate,
      sourceUrl: source.url,
      groupIds: groupId == 'default' ? const {} : {groupId},
      quality: source.quality,
      status: DownloadStatus.queued,
      progress: 0,
      downloadedBytes: 0,
      totalBytes: 0,
      createdAt: now,
      updatedAt: now,
    );
    _jobs[task.id] = (detail: detail, source: source);
    await _mutate((current) {
      final existing = current.tasks.where((item) => item.videoCode == detail.id);
      final validGroups = current.groups.map((group) => group.id).toSet()..remove('default');
      final groups = {...task.groupIds, for (final item in existing) ...item.groupIds};
      return DownloadState(
        groups: current.groups,
        tasks: [
          ...current.tasks.where((item) => item.videoCode != detail.id),
          task.copyWith(groupIds: groups.intersection(validGroups)),
        ],
      );
    });
    scheduleForTest();
  }

  /// 更新一个任务。所有下载过程中的状态变化都走这里。
  ///
  /// 读和写在同一次 [_mutate] 里完成：多个任务同时报进度时各改各的那一条，互不覆盖。
  Future<void> _replace(
    String id,
    DownloadTask Function(DownloadTask) update, {
    bool throttle = false,
  }) {
    if (_disposed) return Future<void>.value();
    // 节流只决定「这次落不落盘」；内存照常更新，否则界面会一格一格地跳。
    final persist = !throttle || _progressWriteThrottle.shouldPersist(DateTime.now());
    return _mutate((current) => DownloadState(groups: current.groups, tasks: current.tasks.map((task) => task.id == id ? update(task) : task).toList()), persist: persist);
  }

  Future<void> retry(String id) async {
    final current = state.value ?? const DownloadState();
    final task = current.tasks.where((item) => item.id == id).firstOrNull;
    if (task == null || task.status != DownloadStatus.failed) return;
    final settings = await ref.read(settingsProvider.future);
    VideoDetail detail;
    VideoSource? source;
    try {
      detail = await ref.read(han1meRepositoryProvider).video(settings.resolvedBaseUrl, task.videoCode);
      source = detail.sources.where((item) => item.quality == task.quality).firstOrNull ?? detail.sources.firstOrNull;
    } catch (_) {
      if (task.sourceUrl?.isEmpty != false) return;
      detail = VideoDetail(id: task.videoCode, title: task.title, coverUrl: task.coverUrl, sources: const [], tags: const [], playlist: const [], related: const []);
      source = VideoSource(quality: task.quality, url: task.sourceUrl!);
    }
    if (source == null) return;
    _jobs[id] = (detail: detail, source: source);
    await _replace(id, (value) => value.copyWith(status: DownloadStatus.queued, progress: 0, downloadedBytes: 0, totalBytes: 0, sourceUrl: source!.url, clearError: true));
    scheduleForTest();
  }

  /// 暂停一批任务。
  ///
  /// 正在下载的那条流会被 [_paused] 打断，已写入的 `.part` 分片保留 —— 下次开始
  /// 时靠 `Range` 头续传，不用从头再来。
  Future<void> pauseTasks(Set<String> ids) async {
    await _mutate((current) {
      final targets = current.tasks.where((task) => ids.contains(task.id) && (task.status == DownloadStatus.downloading || task.status == DownloadStatus.queued)).map((task) => task.id).toSet();
      if (targets.isEmpty) return current;
      _paused.addAll(targets);
      return DownloadState(
        groups: current.groups,
        tasks: current.tasks.map((task) => targets.contains(task.id) ? task.copyWith(status: DownloadStatus.paused) : task).toList(),
      );
    });
  }


  Future<void> resumeTasks(Set<String> ids) async {
    final current = state.value ?? const DownloadState();
    final targets = current.tasks.where((task) => ids.contains(task.id) && (task.status == DownloadStatus.paused || task.status == DownloadStatus.failed)).toList();
    if (targets.isEmpty) return;
    for (final task in targets) {
      _paused.remove(task.id);
      if (task.status == DownloadStatus.failed) {
        await retry(task.id);
        continue;
      }
      // 暂停过的任务可能已经不在本次会话的调度表里（例如重启后想继续），
      // 重新取一次详情页把片源补回来再排队。
      if (!_jobs.containsKey(task.id)) {
        final settings = await ref.read(settingsProvider.future);
        try {
          final detail = await ref.read(han1meRepositoryProvider).video(settings.resolvedBaseUrl, task.videoCode);
          final source = detail.sources.where((item) => item.quality == task.quality).firstOrNull ?? detail.sources.where((item) => !item.url.contains('.m3u8')).firstOrNull;
          if (source == null) continue;
          _jobs[task.id] = (detail: detail, source: source);
          await _replace(task.id, (value) => value.copyWith(sourceUrl: source.url, clearError: true));
        } catch (_) {
          if (task.sourceUrl?.isEmpty != false) continue;
          _jobs[task.id] = (
            detail: VideoDetail(id: task.videoCode, title: task.title, coverUrl: task.coverUrl, sources: const [], tags: const [], playlist: const [], related: const []),
            source: VideoSource(quality: task.quality, url: task.sourceUrl!),
          );
        }
      }
      await _replace(task.id, (value) => value.copyWith(status: DownloadStatus.queued, clearError: true));
    }
    scheduleForTest();
  }

  Future<void> exportCompleted(String destinationPath) async {
    final destination = Directory(destinationPath);
    await destination.create(recursive: true);
    final tasks = (state.value ?? const DownloadState()).tasks.where((task) => task.status == DownloadStatus.completed);
    for (final task in tasks) {
      final source = Directory(path.join(_root.path, task.videoCode));
      if (!await source.exists()) continue;
      await for (final entity in source.list(recursive: true)) {
        if (entity is! File) continue;
        final relativePath = entity.path.substring(source.path.length + 1);
        final target = File(path.join(destination.path, task.videoCode, relativePath));
        await target.parent.create(recursive: true);
        await entity.copy(target.path);
      }
    }
  }

  Future<bool> exportCompletedWithPicker() async {
    if (!Platform.isAndroid) return false;
    final destination = await PlatformService.selectDirectory();
    if (destination == null) return false;
    final temporary = await Directory.systemTemp.createTemp('han1me_win_plus_export_');
    try {
      await exportCompleted(temporary.path);
      await PlatformService.exportDirectory(temporary.path, destination);
      return true;
    } finally {
      if (await temporary.exists()) await temporary.delete(recursive: true);
    }
  }

  /// 调度的可覆盖入口。生产环境就是 [_schedule]；测试里覆盖成空操作，避免真的去下载。
  @visibleForTesting
  void scheduleForTest() => _schedule();

  /// 等所有排队中的落盘写完。测试收尾用。
  @visibleForTesting
  Future<void> flushForTest() async {
    await _writeQueue.catchError((_) {});
  }

  /// 直接更新一个任务的状态，走与下载过程完全相同的 [_replace]。
  /// 测试用它模拟「多条流同时报进度」。
  @visibleForTesting
  Future<void> updateTaskForTest(String id, DownloadTask Function(DownloadTask) update, {bool throttle = false}) => _replace(id, update, throttle: throttle);

  void _schedule() {
    // 定时器与下载完成的回调可能在容器销毁之后才轮到执行：这时再去 read provider
    // 会抛「Tried to read a provider from a ProviderContainer that was already disposed」。
    // 退出应用、切测试用例时都会走到，静默返回即可。
    if (_disposed) return;
    final limit = ref.read(settingsProvider).value?.concurrentDownloads ?? 2;
    while (_running.length < limit) {
      final queued = (state.value?.tasks ?? const <DownloadTask>[]).where((item) => item.status == DownloadStatus.queued && !_paused.contains(item.id) && _jobs.containsKey(item.id) && !_running.contains(item.id));
      final task = queued.isEmpty ? null : queued.first;
      if (task == null) return;
      final job = _jobs[task.id]!;
      _running.add(task.id);
      late final Future<void> runFuture;
      runFuture = _run(task, job.detail, job.source).whenComplete(() {
        _running.remove(task.id);
        if (identical(_runningFutures[task.id], runFuture)) {
          _runningFutures.remove(task.id);
        }
        scheduleForTest();
      });
      _runningFutures[task.id] = runFuture;
    }
  }

  Future<void> _run(DownloadTask task, VideoDetail detail, VideoSource source) async {
    try {
      final directory = Directory(path.join(_root.path, task.videoCode));
      await directory.create(recursive: true);
      final meta = File(path.join(directory.path, 'detail.json'));
      final currentState = state.value ?? const DownloadState();
      final groupNames = _groupNamesForTask(currentState, task.id);
      await meta.writeAsString(jsonEncode({
        'videoCode': detail.id,
        'title': detail.title,
        'coverUrl': detail.coverUrl,
        'artistName': detail.artist,
        'genre': detail.genre,
        'viewsText': detail.views,
        'uploadDate': detail.uploadDate,
        'introduction': detail.description,
        'tags': detail.tags.map((tag) => tag.name).toList(),
        'sourceQuality': source.quality,
        'sourceUrl': source.url,
        if (groupNames.isNotEmpty) 'groupNames': groupNames,
      }));
      await _replace(task.id, (value) => value.copyWith(status: DownloadStatus.downloading));
      final localCoverPath = await _downloadCover(detail.coverUrl, directory);
      if (localCoverPath != null) await _replace(task.id, (value) => value.copyWith(localCoverPath: localCoverPath));
      final quality = source.quality.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_');
      final video = File(path.join(directory.path, 'video_$quality.mp4'));
      await _downloadVideo(source, video, task);
      // 下载途中被暂停或删除：不标记为完成，也不发完成通知。
      if (_paused.contains(task.id) || _cancelled.contains(task.id)) return;
      await _replace(task.id, (value) => value.copyWith(status: DownloadStatus.completed, progress: 1, localVideoPath: video.path, localMetaPath: meta.path, clearError: true));
      // 下载常常在后台跑完，用户不一定盯着界面，补一条系统通知。
      await AppNotifications.downloadFinished(task.title);
    } catch (error) {
      if (_paused.contains(task.id) || _cancelled.contains(task.id)) return;
      await _replace(task.id, (value) => value.copyWith(status: DownloadStatus.failed, errorMessage: '$error'));
    } finally {
      _jobs.remove(task.id);
    }
  }

  /// 多段 Range 并发下载门槛（4MB 以上且服务端声明支持字节区间时启用 4 路分片）。
  static const _parallelMinBytes = 4 * 1024 * 1024;
  static const _parallelSegments = 4;

  Future<void> _downloadVideo(
    VideoSource source,
    File destination,
    DownloadTask task, {
    bool retriedRange = false,
  }) async {
    final taskId = task.id;
    final partial = File('${destination.path}.part');
    final rangesFile = File('${destination.path}.ranges');
    final settings = ref.read(settingsProvider).valueOrNull;
    final baseHeaders = <String, String>{
      ...?source.headers,
      if (source.headers == null && settings != null)
        'Referer': '${settings.resolvedBaseUrl}/watch?v=${task.videoCode}',
    };
    // 已有断点分片元数据时直接走多段续传，无需重新探测。
    if (await rangesFile.exists() && await partial.exists()) {
      final resumed = await _tryResumeParallel(
        source: source,
        destination: destination,
        partial: partial,
        rangesFile: rangesFile,
        taskId: taskId,
        baseHeaders: baseHeaders,
      );
      if (resumed) return;
      // 分片元数据异常或远端不再支持多段时清掉元数据，交由单流续传兜底。
      try {
        if (await rangesFile.exists()) await rangesFile.delete();
      } catch (_) {}
    }

    final received = await partial.exists() ? await partial.length() : 0;
    final headers = <String, String>{
      ...baseHeaders,
      if (received > 0) 'Range': 'bytes=$received-',
    };
    final cancelToken = CancelToken();
    _cancelTokens[taskId] = cancelToken;
    Response<ResponseBody> response;
    try {
      try {
        response = await ref.read(downloadDioProvider).get<ResponseBody>(
          source.url,
          cancelToken: cancelToken,
          options: Options(
            responseType: ResponseType.stream,
            headers: headers.isEmpty ? null : headers,
          ),
        );
      } on DioException catch (error) {
        // 断点偏移超过远端文件长度（HTTP 416）时删掉陈旧分片从头重下一次。
        if (error.response?.statusCode == 416 && received > 0 && !retriedRange) {
          if (await partial.exists()) await partial.delete();
          return await _downloadVideo(
            source,
            destination,
            task,
            retriedRange: true,
          );
        }
        rethrow;
      }
      final rangeAccepted = response.statusCode == 206;
      if (!rangeAccepted && received > 0) {
        if (await partial.exists()) await partial.delete();
        return await _downloadVideo(
          source,
          destination,
          task,
          retriedRange: true,
        );
      }
      final contentLength = response.data?.contentLength ?? -1;
      final total = contentLength < 0
          ? -1
          : (rangeAccepted ? received : 0) + contentLength;
      final acceptRanges =
          response.headers.value(HttpHeaders.acceptRangesHeader)?.toLowerCase() ??
          '';
      // 首次拉取大文件（≥4MB）且服务端显式支持 bytes 区间时，复用第 0 段响应流并拉起其余 3 段并发下载。
      if (received == 0 &&
          response.statusCode == 200 &&
          total >= _parallelMinBytes &&
          acceptRanges.contains('bytes')) {
        await _downloadVideoParallel(
          source: source,
          destination: destination,
          partial: partial,
          rangesFile: rangesFile,
          taskId: taskId,
          total: total,
          baseHeaders: baseHeaders,
          initialStream: response.data!.stream,
          initialCancelToken: cancelToken,
        );
        return;
      }
      var downloaded = rangeAccepted ? received : 0;
      var windowStart = DateTime.now();
      var windowBytes = 0;
      var speedStart = DateTime.now();
      var speedBytes = 0;
      var speed = 0;
      var lastUiEmit = DateTime.fromMillisecondsSinceEpoch(0);
      const uiEmitInterval = Duration(milliseconds: 250);
      const writeBufferThreshold = 256 * 1024;
      final writeBuffer = BytesBuilder(copy: false);
      final sink = partial.openWrite(
        mode: received > 0 && rangeAccepted ? FileMode.append : FileMode.write,
      );
      try {
        await for (final chunk in response.data!.stream) {
          // 每收到一个分片都检查暂停/删除：立即停写并关闭文件句柄。
          if (_paused.contains(taskId) || _cancelled.contains(taskId)) break;
          writeBuffer.add(chunk);
          if (writeBuffer.length >= writeBufferThreshold) {
            sink.add(writeBuffer.takeBytes());
          }
          downloaded += chunk.length;
          windowBytes += chunk.length;
          speedBytes += chunk.length;
          final now = DateTime.now();
          final elapsed = now.difference(speedStart);
          if (elapsed >= const Duration(milliseconds: 800)) {
            speed = (speedBytes / elapsed.inMilliseconds * 1000).round();
            speedStart = now;
            speedBytes = 0;
          }
          // 节流 Riverpod 状态广播（4次/秒），避免每 8-16KB chunk 都复制全表打爆后台 CachePage。
          if (now.difference(lastUiEmit) >= uiEmitInterval) {
            lastUiEmit = now;
            await _replace(
              taskId,
              (value) => value.copyWith(
                progress: total <= 0 ? 0 : (downloaded / total).clamp(0.0, 1.0),
                downloadedBytes: downloaded,
                totalBytes: total,
                speedBytesPerSecond: speed,
              ),
              throttle: true,
            );
          }
          final limit = ref.read(settingsProvider).value?.downloadSpeedLimitMbps ?? 0;
          if (limit > 0) {
            final elapsed = DateTime.now().difference(windowStart);
            final target = Duration(
              microseconds: (windowBytes * Duration.microsecondsPerSecond / (limit * 1024 * 1024)).round(),
            );
            if (target > elapsed) await Future<void>.delayed(target - elapsed);
            if (DateTime.now().difference(windowStart) >= const Duration(seconds: 1)) {
              windowStart = DateTime.now();
              windowBytes = 0;
            }
          }
        }
        if (writeBuffer.isNotEmpty) {
          sink.add(writeBuffer.takeBytes());
        }
      } finally {
        await sink.close();
      }
      // 暂停或取消时补发一次最终已落盘字节数，保证 UI 与磁盘进度一致。
      if (_paused.contains(taskId) || _cancelled.contains(taskId)) {
        if (!_cancelled.contains(taskId)) {
          await _replace(
            taskId,
            (value) => value.copyWith(
              progress: total <= 0 ? 0 : (downloaded / total).clamp(0.0, 1.0),
              downloadedBytes: downloaded,
              totalBytes: total,
              speedBytesPerSecond: 0,
            ),
          );
        }
        return;
      }
      // 严格校验字节完整性：网络提前断开时保留 `.part` 供续传，绝不把残缺文件标为完成。
      if (total > 0 && downloaded < total) {
        throw HttpException('Download truncated ($downloaded/$total bytes)');
      }
      if (await destination.exists()) await destination.delete();
      await partial.rename(destination.path);
    } finally {
      if (identical(_cancelTokens[taskId], cancelToken)) {
        _cancelTokens.remove(taskId);
      }
    }
  }

  /// 尝试从 `.ranges` 分片断点文件恢复多段并发下载。
  Future<bool> _tryResumeParallel({
    required VideoSource source,
    required File destination,
    required File partial,
    required File rangesFile,
    required String taskId,
    required Map<String, String> baseHeaders,
  }) async {
    try {
      final raw = jsonDecode(await rangesFile.readAsString());
      if (raw is! Map<String, dynamic>) return false;
      final total = (raw['total'] as num?)?.toInt() ?? 0;
      final rawSegments = raw['segments'] as List?;
      if (total < _parallelMinBytes || rawSegments == null || rawSegments.isEmpty) {
        return false;
      }
      final segments = <_DownloadSegment>[];
      for (final item in rawSegments) {
        if (item is! Map) return false;
        final start = (item['start'] as num?)?.toInt();
        final current = (item['current'] as num?)?.toInt();
        final end = (item['end'] as num?)?.toInt();
        if (start == null || current == null || end == null) return false;
        if (start < 0 || current < start || end < start || end >= total) return false;
        segments.add(_DownloadSegment(start: start, current: current, end: end));
      }
      final cancelToken = CancelToken();
      _cancelTokens[taskId] = cancelToken;
      try {
        await _downloadVideoParallel(
          source: source,
          destination: destination,
          partial: partial,
          rangesFile: rangesFile,
          taskId: taskId,
          total: total,
          baseHeaders: baseHeaders,
          existingSegments: segments,
          initialCancelToken: cancelToken,
        );
        return true;
      } finally {
        if (identical(_cancelTokens[taskId], cancelToken)) {
          _cancelTokens.remove(taskId);
        }
      }
    } catch (_) {
      return false;
    }
  }

  /// 多段 Range 并发下载器：4 路分片写入同一 `.part` 文件并持久化 `.ranges` 断点。
  Future<void> _downloadVideoParallel({
    required VideoSource source,
    required File destination,
    required File partial,
    required File rangesFile,
    required String taskId,
    required int total,
    required Map<String, String> baseHeaders,
    required CancelToken initialCancelToken,
    Stream<Uint8List>? initialStream,
    List<_DownloadSegment>? existingSegments,
  }) async {
    final segments = existingSegments ??
        () {
          final partSize = (total / _parallelSegments).ceil();
          final list = <_DownloadSegment>[];
          for (var i = 0; i < _parallelSegments; i++) {
            final start = i * partSize;
            if (start >= total) break;
            final end = math.min(total - 1, start + partSize - 1);
            list.add(_DownloadSegment(start: start, current: start, end: end));
          }
          return list;
        }();

    final raf = await partial.open(mode: existingSegments != null ? FileMode.writeOnlyAppend : FileMode.write);
    var downloaded = segments.fold<int>(0, (sum, seg) => sum + (seg.current - seg.start));
    var speedStart = DateTime.now();
    var speedBytes = 0;
    var speed = 0;
    var windowStart = DateTime.now();
    var windowBytes = 0;
    var lastUiEmit = DateTime.fromMillisecondsSinceEpoch(0);
    var lastRangePersist = DateTime.fromMillisecondsSinceEpoch(0);
    const uiEmitInterval = Duration(milliseconds: 250);
    const rangePersistInterval = Duration(seconds: 2);
    const writeBufferThreshold = 256 * 1024;
    var writeChain = Future<void>.value();
    var rateLimited = false;
    final subCancelTokens = <CancelToken>[initialCancelToken];

    Future<void> writeAt(int offset, Uint8List bytes) {
      final task = writeChain.then((_) async {
        await raf.setPosition(offset);
        await raf.writeFrom(bytes);
      });
      writeChain = task.catchError((_) {});
      return task;
    }

    Future<void> persistRanges({bool force = false}) async {
      final now = DateTime.now();
      if (!force && now.difference(lastRangePersist) < rangePersistInterval) return;
      lastRangePersist = now;
      try {
        await rangesFile.writeAsString(
          jsonEncode({
            'total': total,
            'segments': [
              for (final seg in segments)
                {'start': seg.start, 'current': seg.current, 'end': seg.end},
            ],
          }),
          flush: true,
        );
      } catch (_) {}
    }

    void cancelAllSubStreams(String reason) {
      for (final token in subCancelTokens) {
        if (!token.isCancelled) token.cancel(reason);
      }
    }

    Future<void> onBytesReceived(int count) async {
      downloaded += count;
      speedBytes += count;
      windowBytes += count;
      final now = DateTime.now();
      final elapsed = now.difference(speedStart);
      if (elapsed >= const Duration(milliseconds: 800)) {
        speed = (speedBytes / elapsed.inMilliseconds * 1000).round();
        speedStart = now;
        speedBytes = 0;
      }
      if (now.difference(lastUiEmit) >= uiEmitInterval) {
        lastUiEmit = now;
        await _replace(
          taskId,
          (value) => value.copyWith(
            progress: (downloaded / total).clamp(0.0, 1.0),
            downloadedBytes: downloaded,
            totalBytes: total,
            speedBytesPerSecond: speed,
          ),
          throttle: true,
        );
        unawaited(persistRanges());
      }
      final limit = ref.read(settingsProvider).value?.downloadSpeedLimitMbps ?? 0;
      if (limit > 0) {
        final winElapsed = DateTime.now().difference(windowStart);
        final target = Duration(
          microseconds: (windowBytes * Duration.microsecondsPerSecond / (limit * 1024 * 1024)).round(),
        );
        if (target > winElapsed) {
          await Future<void>.delayed(target - winElapsed);
        }
        if (DateTime.now().difference(windowStart) >= const Duration(seconds: 1)) {
          windowStart = DateTime.now();
          windowBytes = 0;
        }
      }
    }

    Future<void> runSegment(
      _DownloadSegment seg, {
      Stream<Uint8List>? reuseStream,
      CancelToken? reuseCancel,
    }) async {
      if (seg.done) return;
      final segToken = reuseCancel ?? CancelToken();
      if (reuseCancel == null) subCancelTokens.add(segToken);
      Stream<Uint8List> stream;
      if (reuseStream != null) {
        stream = reuseStream;
      } else {
        Response<ResponseBody> res;
        try {
          res = await ref.read(downloadDioProvider).get<ResponseBody>(
            source.url,
            cancelToken: segToken,
            options: Options(
              responseType: ResponseType.stream,
              headers: {
                ...baseHeaders,
                'Range': 'bytes=${seg.current}-${seg.end}',
              },
            ),
          );
        } on DioException catch (error) {
          if (error.response?.statusCode == 429) {
            rateLimited = true;
            cancelAllSubStreams('rate-limited');
            return;
          }
          if (CancelToken.isCancel(error)) return;
          rethrow;
        }
        if (res.statusCode != 206) {
          // 服务端实际不接受 Range 时降级单流，不让多段互相覆写。
          rateLimited = true;
          cancelAllSubStreams('range-unsupported');
          return;
        }
        stream = res.data!.stream;
      }

      final buf = BytesBuilder(copy: false);
      var writeOffset = seg.current;
      try {
        await for (final chunk in stream) {
          if (_paused.contains(taskId) || _cancelled.contains(taskId) || rateLimited) {
            break;
          }
          final remaining = (seg.end + 1) - seg.current;
          if (remaining <= 0) {
            // 复用的第 0 段全量流已读满本段范围，主动取消后续传输。
            if (reuseStream != null && !segToken.isCancelled) {
              segToken.cancel('segment-0-complete');
            }
            break;
          }
          final slice = chunk.length <= remaining
              ? chunk
              : Uint8List.sublistView(chunk, 0, remaining);
          buf.add(slice);
          seg.current += slice.length;
          if (buf.length >= writeBufferThreshold) {
            final data = buf.takeBytes();
            await writeAt(writeOffset, data);
            writeOffset += data.length;
          }
          await onBytesReceived(slice.length);
          if (seg.done && reuseStream != null) {
            if (!segToken.isCancelled) segToken.cancel('segment-0-complete');
            break;
          }
        }
      } on DioException catch (error) {
        if (!CancelToken.isCancel(error)) rethrow;
      } finally {
        if (buf.isNotEmpty) {
          final data = buf.takeBytes();
          await writeAt(writeOffset, data);
        }
      }
    }

    try {
      // 首次分片前预分配目标长度，确保任意顺序的随机偏移写盘在 Windows NTFS 上零碎片。
      if (existingSegments == null) {
        await raf.truncate(total);
        await persistRanges(force: true);
      }
      // 为暂停/删除监听提供主令牌级联取消。
      unawaited(
        initialCancelToken.whenCancel.then((_) {
          if (_paused.contains(taskId) || _cancelled.contains(taskId)) {
            cancelAllSubStreams('parent-cancelled');
          }
        }),
      );
      await Future.wait([
        for (var i = 0; i < segments.length; i++)
          runSegment(
            segments[i],
            reuseStream: i == 0 ? initialStream : null,
            reuseCancel: i == 0 ? initialCancelToken : null,
          ),
      ]);
      await writeChain;
    } finally {
      try {
        await raf.flush();
      } catch (_) {}
      try {
        await raf.close();
      } catch (_) {}
    }

    if (_paused.contains(taskId) || _cancelled.contains(taskId)) {
      if (!_cancelled.contains(taskId)) {
        await persistRanges(force: true);
        await _replace(
          taskId,
          (value) => value.copyWith(
            progress: (downloaded / total).clamp(0.0, 1.0),
            downloadedBytes: downloaded,
            totalBytes: total,
            speedBytesPerSecond: 0,
          ),
        );
      }
      return;
    }

    // 遇 429 限流或远端拒绝 Range：清理临时分片并平滑降级为单流下载，不报错失败。
    if (rateLimited) {
      try {
        if (await rangesFile.exists()) await rangesFile.delete();
        if (await partial.exists()) await partial.delete();
      } catch (_) {}
      await _downloadVideoSingleStream(source, destination, taskId, baseHeaders);
      return;
    }

    if (segments.any((seg) => !seg.done)) {
      await persistRanges(force: true);
      throw HttpException('Parallel download truncated ($downloaded/$total bytes)');
    }
    try {
      if (await rangesFile.exists()) await rangesFile.delete();
    } catch (_) {}
    if (await destination.exists()) await destination.delete();
    await partial.rename(destination.path);
  }

  /// 降级用的纯单流下载路径（仅在多段遭遇 429 或远端拒 Range 时启用）。
  Future<void> _downloadVideoSingleStream(
    VideoSource source,
    File destination,
    String taskId,
    Map<String, String> baseHeaders,
  ) async {
    final partial = File('${destination.path}.part');
    final cancelToken = CancelToken();
    _cancelTokens[taskId] = cancelToken;
    try {
      final response = await ref.read(downloadDioProvider).get<ResponseBody>(
        source.url,
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.stream,
          headers: baseHeaders.isEmpty ? null : baseHeaders,
        ),
      );
      final total = response.data?.contentLength ?? -1;
      var downloaded = 0;
      var speedStart = DateTime.now();
      var speedBytes = 0;
      var speed = 0;
      var lastUiEmit = DateTime.fromMillisecondsSinceEpoch(0);
      final buf = BytesBuilder(copy: false);
      final sink = partial.openWrite(mode: FileMode.write);
      try {
        await for (final chunk in response.data!.stream) {
          if (_paused.contains(taskId) || _cancelled.contains(taskId)) break;
          buf.add(chunk);
          if (buf.length >= 256 * 1024) sink.add(buf.takeBytes());
          downloaded += chunk.length;
          speedBytes += chunk.length;
          final now = DateTime.now();
          final elapsed = now.difference(speedStart);
          if (elapsed >= const Duration(milliseconds: 800)) {
            speed = (speedBytes / elapsed.inMilliseconds * 1000).round();
            speedStart = now;
            speedBytes = 0;
          }
          if (now.difference(lastUiEmit) >= const Duration(milliseconds: 250)) {
            lastUiEmit = now;
            await _replace(
              taskId,
              (value) => value.copyWith(
                progress: total <= 0 ? 0 : (downloaded / total).clamp(0.0, 1.0),
                downloadedBytes: downloaded,
                totalBytes: total,
                speedBytesPerSecond: speed,
              ),
              throttle: true,
            );
          }
        }
        if (buf.isNotEmpty) sink.add(buf.takeBytes());
      } finally {
        await sink.close();
      }
      if (_paused.contains(taskId) || _cancelled.contains(taskId)) return;
      if (total > 0 && downloaded < total) {
        throw HttpException('Download truncated ($downloaded/$total bytes)');
      }
      if (await destination.exists()) await destination.delete();
      await partial.rename(destination.path);
    } finally {
      if (identical(_cancelTokens[taskId], cancelToken)) {
        _cancelTokens.remove(taskId);
      }
    }
  }

  List<String> _groupNamesForTask(DownloadState current, String taskId) {
    final latest = current.tasks.where((item) => item.id == taskId).firstOrNull;
    if (latest == null || latest.groupIds.isEmpty) return const [];
    final namesById = {
      for (final group in current.groups)
        if (group.id != 'default' && group.name.trim().isNotEmpty) group.id: group.name.trim(),
    };
    return [
      for (final id in latest.groupIds)
        if (namesById[id] case final name?) name,
    ];
  }

  Future<String?> _downloadCover(String? url, Directory directory) async {
    if (url == null || url.isEmpty) return null;
    final cover = File(path.join(directory.path, 'cover.jpg'));
    try {
      await ref.read(downloadDioProvider).download(url, cover.path);
      return cover.path;
    } catch (_) {
      return null;
    }
  }
}

/// 单个并发 Range 下载分片的起止与当前写入游标。
class _DownloadSegment {
  _DownloadSegment({
    required this.start,
    required this.current,
    required this.end,
  });

  final int start;
  int current;
  final int end;

  bool get done => current > end;
}
