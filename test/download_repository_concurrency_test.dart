// 回归测试：缓存仓库的「读-改-写」竞态（issue #20）。
//
// 现象：多线程缓存时进度反复回退；批量选集时只有一部分集数被加入缓存。
// 根因：每个方法先读一份状态快照、基于它算新状态、再把**整个状态**写回。写队列只保证写文件
// 不交错，保证不了「读」看到的是上一个写的结果 —— 并发时后写的把先写的整个覆盖掉。
//
// **覆盖范围与局限（重要）**
// 这里的用例守的是「修复之后这些行为正确」：批量加任务不丢、并发进度互不覆盖、节流期间只进内存的
// 进度在下次落盘时被带上。它们**没有**被验证为「在旧实现上会失败」——旧 bug 的触发依赖真实下载
// 时网络 IO 让出事件循环的节奏，纯单元测试里难以稳定重现（多次把实现退回旧写法，这些用例仍然通过）。
// 「读快照 → 整份写回」确实会丢数据的独立最小复现见提交说明；改动这块代码时不要只依赖这些用例。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show Uint8List;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/data/local/download_repository.dart';
import 'package:han1me_win_plus/src/domain/models/download.dart';
import 'package:han1me_win_plus/src/domain/models/video.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';

/// 下载路径指向本次测试的临时目录：隔离于用户真实的缓存盘。
class _Settings extends SettingsController {
  _Settings(this.downloadPath);

  final String downloadPath;

  @override
  Future<AppSettings> build() async => AppSettings(downloadPath: downloadPath);
}

/// 真实的 DownloadController，只把调度覆盖成空操作：不真的去下载。
class _Controller extends DownloadController {
  @override
  void scheduleForTest() {}
}

VideoDetail _detail(String id) => VideoDetail(
      id: id,
      title: '第 $id 集',
      coverUrl: '',
      sources: const [],
      tags: const [],
      playlist: const [],
      related: const [],
    );

VideoSource _source(String id) => VideoSource(quality: '1080', url: 'https://example.invalid/$id.mp4');

/// 下载用的网络：任何请求都直接失败，测试绝不会真的联网。
Dio _offlineDio() => Dio()..httpClientAdapter = _RefusingAdapter();

class _RefusingAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async =>
      throw DioException.connectionError(requestOptions: options, reason: 'offline');

  @override
  void close({bool force = false}) {}
}

void main() {
  late Directory root;
  late ProviderContainer container;

  Future<_Controller> use() async {
    root = await Directory.systemTemp.createTemp('han1me_win_plus_store_test_');
    // 预先放一个空索引：真实的 build() 会读这个文件。读一个不存在的文件在纯 dart:io 的测试里会挂住，
    // 所以这里给一个确定的起点，而不是依赖「文件不存在」那条路径。
    await File('${root.path}/download_store.json').writeAsString('{"groups":[],"tasks":[]}');
    container = ProviderContainer(overrides: [
      settingsProvider.overrideWith(() => _Settings(root.path)),
      downloadDioProvider.overrideWithValue(_offlineDio()),
      downloadProvider.overrideWith(_Controller.new),
    ]);
    addTearDown(() async {
      // 先等所有排队中的落盘写完，再释放：否则句柄没放开，临时目录删不掉。
      final controller = container.read(downloadProvider.notifier);
      await controller.flushForTest();
      container.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (await root.exists()) await root.delete(recursive: true);
    });
    await container.read(downloadProvider.future);
    return container.read(downloadProvider.notifier) as _Controller;
  }

  DownloadState state() => container.read(downloadProvider).requireValue;

  Future<Map<String, dynamic>> readDisk() async =>
      jsonDecode(await File('${root.path}/download_store.json').readAsString()) as Map<String, dynamic>;

  test('隔离检查：测试目录就是临时目录，没有读到真实缓存盘上的任务', () async {
    await use();
    expect(state().tasks, isEmpty, reason: '临时目录是空的，一开始不该有任何任务');
  });

  test('批量并发加任务：一个都不少（旧写法会丢掉大部分）', () async {
    final controller = await use();
    // 模拟一次选了 12 集：每个 create 之间让出一次事件循环，和真实批量选集的节奏一致。
    // 没有这个间隙，同步的「读-改-写」会各自一口气跑完，反而测不出竞态。
    final futures = <Future<void>>[];
    for (var i = 0; i < 12; i++) {
      futures.add(controller.create(_detail('e$i'), _source('e$i'), 'default'));
      await Future<void>.delayed(Duration.zero);
    }
    await Future.wait(futures);
    final codes = state().tasks.map((task) => task.videoCode).toSet();
    expect(codes, hasLength(12), reason: '12 集都要在');
    expect(codes, containsAll([for (var i = 0; i < 12; i++) 'e$i']));
    // 落盘的内容也要一致：不能只是内存里对、磁盘上还是旧的。
    await controller.flushForTest();
    expect((await readDisk())['tasks'], hasLength(12), reason: '磁盘上的索引与内存一致');
  });

  test('两个任务同时报进度：各自的进度都保留，不会互相覆盖', () async {
    final controller = await use();
    await controller.create(_detail('a'), _source('a'), 'default');
    await controller.create(_detail('b'), _source('b'), 'default');
    // 两条流交错报进度。每一步都必须基于上一步的结果叠加。
    await Future.wait([
      controller.updateTaskForTest('a', (task) => task.copyWith(progress: .1, downloadedBytes: 10)),
      controller.updateTaskForTest('b', (task) => task.copyWith(progress: .2, downloadedBytes: 20)),
    ]);
    await Future.wait([
      controller.updateTaskForTest('a', (task) => task.copyWith(progress: .3, downloadedBytes: 30)),
      controller.updateTaskForTest('b', (task) => task.copyWith(progress: .4, downloadedBytes: 40)),
    ]);
    final a = state().tasks.firstWhere((task) => task.id == 'a');
    final b = state().tasks.firstWhere((task) => task.id == 'b');
    expect(a.progress, closeTo(.3, 1e-9), reason: 'a 的进度走到 .3，没有被 b 的更新冲回去');
    expect(b.progress, closeTo(.4, 1e-9), reason: 'b 的进度走到 .4，没有被 a 的更新冲回去');
    expect(state().tasks, hasLength(2), reason: '两个任务都在，谁也没把谁挤掉');
  });

  test('进度只进内存（节流）时，下一次落盘写的是最新状态', () async {
    final controller = await use();
    await controller.create(_detail('a'), _source('a'), 'default');
    // 节流窗口内的进度更新不落盘，只进内存。
    await controller.updateTaskForTest('a', (task) => task.copyWith(progress: .5), throttle: true);
    expect(state().tasks.single.progress, .5, reason: '内存立刻更新');
    // 再来一次真正的落盘，必须把 .5 一起带上，而不是用排队时的旧快照盖掉。
    await controller.updateTaskForTest('a', (task) => task.copyWith(status: DownloadStatus.paused));
    await controller.flushForTest();
    final stored = ((await readDisk())['tasks'] as List).single as Map<String, dynamic>;
    expect(stored['progress'], .5, reason: '落盘带上了节流期间只进内存的进度');
    expect(stored['status'], DownloadStatus.paused.name);
  });
}
