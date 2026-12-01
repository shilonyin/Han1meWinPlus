import 'dart:async';

import '../../domain/models/comic.dart';

/// 一本书的详情，可能来自磁盘快照、也可能来自网络。
///
/// 详情页原先只等网络：冷启动后进一本看过的书，要等详情接口回来才看到目录。
/// 但章节目录已经落在快照里了。这里把「先交快照、网络回来后替换」的时序收在一处，
/// provider 与页面都不用各自处理两种状态。
///
/// 快照只有章节列表：标题、封面、简介要等网络。界面按 [isSnapshot] 决定哪些位置先留空。
/// [ComicDetailSnapshot.load] 里给 network 的错误处理器返回的占位值，没人读它。
const _ignored = ComicDetail(
  id: '',
  title: '',
  coverUrl: '',
  pageCount: 0,
  tags: [],
  imageUrls: [],
);

class ComicDetailSnapshot {
  const ComicDetailSnapshot._({required this.detail, required this.isSnapshot, required this.network});

  /// 直接给出完整数据，没有快照阶段。测试替身与「数据已经在手上」的调用方用这个。
  ComicDetailSnapshot.ready(ComicDetail detail)
      : this._(detail: detail, isSnapshot: false, network: Future.value(detail));

  /// 现在能交给界面的数据：有快照就是快照，否则就是网络结果。
  final ComicDetail detail;

  /// [detail] 是否来自磁盘快照。
  final bool isSnapshot;

  /// 网络结果。有快照时用它等完整数据；没有快照时直接拿 [detail] 即可。
  ///
  /// 拆成两个字段而不是一个可空的 Future：可空的 Future 被 await 后类型仍是可空，
  /// 调用方每次都要判空，而「有快照」这件事已经由 [isSnapshot] 表达了。
  final Future<ComicDetail> network;

  /// 先读快照再发网络请求。两者并行：读盘很快，但不该让它挡在网络请求前面。
  ///
  /// 没有快照时直接等网络，不交一个空壳出去：空壳会让页面先闪一下「没有章节」。
  /// 有快照时网络失败不抛出：目录仍可看，页面按错误态提示即可。
  static Future<ComicDetailSnapshot> load(
    String id, {
    required Future<List<ComicChapter>?> Function() cached,
    required Future<ComicDetail> Function() fresh,
  }) async {
    // 网络请求与读盘并行。但源站出错时 fresh() 可能同步抛，用 Future.sync 包住的话
    // 错误会立刻冒成未处理异常，读盘还没开始就挂了。推到下一个微任务再跑：
    // 读盘先拿到结果，网络失败后由拿到 network 的那一方处理。
    final network = Future<ComicDetail>.microtask(fresh);
    // 有快照时界面不等 network（目录已经先出来了），源站失败的错误就没人接，
    // 会冒成未处理异步异常。这里挂一个空处理器给错误一个归属；原 Future 原样保留，
    // 「继续阅读」那种真要等网络的地方仍然能拿到错误并提示用户。
    unawaited(network.catchError((Object _) => _ignored));
    final chapters = await cached();
    if (chapters == null || chapters.isEmpty) {
      return ComicDetailSnapshot._(detail: await network, isSnapshot: false, network: network);
    }
    final snapshot = ComicDetail(
      id: id,
      title: '',
      coverUrl: '',
      pageCount: 0,
      tags: const [],
      imageUrls: const [],
      chapters: chapters,
    );
    return ComicDetailSnapshot._(detail: snapshot, isSnapshot: true, network: network);
  }
}
