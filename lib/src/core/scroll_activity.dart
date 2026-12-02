/// 全局滚动活动的轻量标记。
///
/// 悬停预览、人脸检测这类会抢 CPU 或起解码器的后台任务，在用户拖动或滚动时应该让路：
/// 它们最贵的启动步骤（起一路解码器、跑一次人脸检测）恰好落在拖拽最敏感的那几百毫秒里。
/// 这里既记最后一次滚动通知的时间，也支持注册回调，让已持有解码器的一侧立刻释放。
/// 名字带 Tracker 是为了避开 Flutter 自带的 `ScrollActivity`。
abstract final class ScrollActivityTracker {
  static DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);

  static final List<void Function()> _listeners = <void Function()>[];

  /// 注册「滚动开始」回调，返回注销函数。
  static void Function() addListener(void Function() listener) {
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }

  /// 界面收到任何滚动通知时调用。
  static void note() {
    _last = DateTime.now();
    if (_listeners.isEmpty) return;
    for (final listener in List<void Function()>.of(_listeners)) {
      listener();
    }
  }

  /// 最近 300ms 内滚动过。
  static bool get isScrolling =>
      DateTime.now().difference(_last).inMilliseconds < 300;
}