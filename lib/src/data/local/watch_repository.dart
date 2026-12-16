import 'dart:math';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../domain/models/library.dart';
import 'json_store.dart';

class WatchState {
  const WatchState({this.continueItems = const [], this.histories = const []});
  final List<WatchProgress> continueItems;
  final List<WatchHistory> histories;
  Map<String, dynamic> toJson() => {'continueItems': continueItems.map((item) => item.toJson()).toList(), 'histories': histories.map((item) => item.toJson()).toList()};
  factory WatchState.fromJson(Map<String, dynamic> json) => WatchState(continueItems: ((json['continueItems'] as List?) ?? const []).whereType<Map>().map((item) => WatchProgress.fromJson(Map<String, dynamic>.from(item))).toList(), histories: ((json['histories'] as List?) ?? const []).whereType<Map>().map((item) => WatchHistory.fromJson(Map<String, dynamic>.from(item))).toList());
}
final watchProvider = AsyncNotifierProvider<WatchController, WatchState>(WatchController.new);
class WatchController extends AsyncNotifier<WatchState> {
  WatchController({JsonStore? store}) : _store = store ?? JsonStore();
  final JsonStore _store;
  Future<void> _writeQueue = Future.value();
  Future<void> flush() => _writeQueue;
  @override Future<WatchState> build() async => WatchState.fromJson(await _store.read('watch_store.json'));
  Future<void> _save(WatchState value) async { await _store.write('watch_store.json', value.toJson()); state = AsyncData(value); }
  Future<void> _enqueue(Future<void> Function() operation) {
    final next = _writeQueue.then((_) => operation());
    _writeQueue = next.catchError((_) {});
    return next;
  }
  Future<void> progress({required String id, required String title, String? coverUrl, required int positionMs, required int durationMs}) => _enqueue(() async { final current = await future; final item = WatchProgress(videoCode: id, title: title, coverUrl: coverUrl, positionMs: max(positionMs, 0), durationMs: max(durationMs, 0), updatedAt: DateTime.now().millisecondsSinceEpoch); await _save(WatchState(continueItems: [item, ...current.continueItems.where((existing) => existing.videoCode != id)].take(6).toList(), histories: current.histories)); });
  Future<void> addTime(String id, String title, int watchedMs, {String? coverUrl}) { if (watchedMs <= 0) return Future.value(); return _enqueue(() async { final current = await future; final now = DateTime.now(); final date = '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}'; final history = WatchHistory(id: '${now.microsecondsSinceEpoch}-${Random().nextInt(1 << 32)}', videoCode: id, title: title, watchedMs: watchedMs, date: date, createdAt: now.millisecondsSinceEpoch, coverUrl: coverUrl); await _save(WatchState(continueItems: current.continueItems, histories: [...current.histories, history])); }); }
  /// 从「继续观看」彻底删除某部视频：进度与历史记录一并清掉。
  Future<void> removeProgress(String videoCode) => _enqueue(() async {
    final current = await future;
    await _save(WatchState(
      continueItems: current.continueItems
          .where((item) => item.videoCode != videoCode)
          .toList(),
      histories: current.histories
          .where((item) => item.videoCode != videoCode)
          .toList(),
    ));
  });
  Future<void> deleteHistories(Set<String> ids) => _enqueue(() async { final current = await future; await _save(WatchState(continueItems: current.continueItems, histories: current.histories.where((item) => !ids.contains(item.id)).toList())); });
  Future<void> replace(WatchState value) => _enqueue(() => _save(value));

  /// 把站点上的观看历史并进本地。
  ///
  /// 站点历史（`/user/{id}/histories`）只有「看过哪部、什么时候」，
  /// 本地历史还有「看了多久」（[WatchHistory.watchedMs]）。所以是**合并**：
  ///   · 本地已有的同一部片子：保留本地的观看时长，只补上站点有而本地缺的封面与时间；
  ///   · 本地没有的：用站点记录建一条，观看时长按片长估（站点不告诉看了多久）。
  ///
  /// [addedAt] 是站点记录里的排序依据；解析不到时按「比现有都新」处理，
  /// 免得这批记录被排到本地记录后面、看着像没同步上。
  Future<void> mergeRemoteHistory(List<FollowingVideo> remote) => _enqueue(() async {
    final current = await future;
    if (remote.isEmpty) return;
    final byCode = <String, WatchHistory>{for (final item in current.histories) item.videoCode: item};
    // 站点记录是「新的在前」，倒着遍历让最早的一条留到最后。
    for (final video in remote.reversed) {
      final existing = byCode[video.videoCode];
      if (existing != null) {
        byCode[video.videoCode] = WatchHistory(
          id: existing.id,
          videoCode: existing.videoCode,
          title: existing.title,
          watchedMs: existing.watchedMs,
          date: existing.date,
          createdAt: existing.createdAt,
          coverUrl: existing.coverUrl ?? video.coverUrl,
        );
        continue;
      }
      final at = video.addedAt > 0 ? video.addedAt : DateTime.now().millisecondsSinceEpoch;
      final when = DateTime.fromMillisecondsSinceEpoch(at);
      byCode[video.videoCode] = WatchHistory(
        // id 带 `site:` 前缀：删除本地历史时能看出这条是站点来的。
        id: 'site:${video.videoCode}',
        videoCode: video.videoCode,
        title: video.title,
        watchedMs: _parseDurationMs(video.duration),
        date: '${when.year.toString().padLeft(4, '0')}-${when.month.toString().padLeft(2, '0')}-${when.day.toString().padLeft(2, '0')}',
        createdAt: at,
        coverUrl: video.coverUrl,
      );
    }
    final merged = byCode.values.toList()..sort((left, right) => left.createdAt.compareTo(right.createdAt));
    await _save(WatchState(continueItems: current.continueItems, histories: merged));
  });

  /// 「12:34」/「1:02:03」这类时长文本 → 毫秒；解析不出来按 0 处理。
  static int _parseDurationMs(String? text) {
    final parts = (text ?? '').trim().split(':').where((part) => part.trim().isNotEmpty).toList();
    if (parts.isEmpty) return 0;
    var seconds = 0;
    for (final part in parts) {
      final value = int.tryParse(part.trim());
      if (value == null) return 0;
      seconds = seconds * 60 + value;
    }
    return seconds * 1000;
  }
}
