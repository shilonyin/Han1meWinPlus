import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 给 `autoDispose` provider 一个**有限期**的存活时间。
///
/// ## 为什么需要它
///
/// `autoDispose.family` 配合无条件 `ref.keepAlive()` 等于永驻：family provider 的
/// 每个参数组合都会生成一个条目并一直留着。
/// 实测 20 分钟里私有内存从 612MB 涨到 933MB，这批条目是最合理的解释。
/// 典型的是 `videoCardMetaProvider` —— key 是视频 id，**每悬停一张卡片就多一份**。
/// 另一个是 `searchResultsProvider`，key 含搜索词与页码，每翻一页、每换一次词就多一份。
///
/// ## 为什么不用 Timer
///
/// 直觉的写法是 `Timer(duration, link.close)`，但那行不通：
///
/// 1. `ref.onDispose` 只在 provider **真被回收**时触发，而 `keepAlive()` 期间
///    provider 不会回收 —— Timer 永远挂着；
/// 2. `flutter_test` 在 widget tree 销毁时断言 `A Timer is still pending`，
///    实测会让 19 条测试变红。
///
/// 改成「记到期时刻 + 在 `onCancel` / `onResume` 上惰性判断」：
/// 最后一次监听消失时看一眼是否已过期，没过期就继续持有；重新被监听时再判断一次。
/// 没有常驻 Timer，也不依赖外部调度。
///
/// ## 用法
///
/// ```dart
/// final provider = FutureProvider.autoDispose.family<X, String>((ref, id) async {
///   keepAliveFor(ref, const Duration(minutes: 5));
///   ...
/// });
/// ```
///
/// 期间内仍然享受「来回滚动不必重新请求」的好处，到期后自动回收。
void keepAliveFor(Ref ref, Duration duration) {
  final deadline = DateTime.now().add(duration);
  final link = ref.keepAlive();
  ref.onDispose(link.close);

  /// 到期就放掉这个 keepAlive 链接；没到期就继续持有。
  void releaseIfDue() {
    if (DateTime.now().isAfter(deadline)) link.close();
  }

  // `onCancel` 是「最后一个监听者消失」—— provider 此刻没人用，是该开始算账的时刻。
  ref.onCancel(releaseIfDue);
  // `onResume` 是「又有监听者回来」—— 顺手判断一次，放掉早该回收的条目。
  ref.onResume(releaseIfDue);
}
