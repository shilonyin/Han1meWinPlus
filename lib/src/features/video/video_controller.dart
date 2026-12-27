import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/keep_alive_for.dart';
import '../../core/request_priority.dart';

import '../../data/han1me_repository.dart';
import '../../domain/models/video.dart';
import '../settings/settings_controller.dart';
import '../account/account_controller.dart';
import '../shared/comments_page.dart' show CommentSort;

final videoTabProvider = StateProvider.autoDispose.family<int, String>((ref, id) => 0);

/// 播放页右侧信息栏是否收起（主窗口播放页用；独立播放窗口没有这个概念，值不会被读到）。
///
/// 提到 provider 是因为「收起」这个状态要被两个互不为祖先的组件读到：
/// 一个是 [VideoPageBody] 里的布局（决定侧栏宽度动画到 0），另一个是页面
/// 底层的写评论悬浮按钮 —— 侧栏收起后评论列表根本看不见，那个按钮必须跟着消失，
/// 否则就是「右侧 UI 收起来了，按钮还挂在右下角」。
final videoSidebarCollapsedProvider = StateProvider.autoDispose.family<bool, String>(
  (ref, id) => false,
);
final videoCommentSortProvider = StateProvider.autoDispose.family<CommentSort, String>((ref, id) => CommentSort.latest);
final selectedCommentVideoIdProvider = StateProvider.autoDispose.family<String, String>((ref, id) => id);

/// 当前影片在多版本片源中所选中的版本键（空串表示沿用官网默认激活版本）。
final videoVersionProvider = StateProvider.autoDispose.family<String, String>((ref, id) => '');
final favoriteOverrideProvider = StateProvider.autoDispose.family<bool?, String>((ref, id) => null);
final dislikeOverrideProvider = StateProvider.autoDispose.family<bool?, String>((ref, id) => null);
final subscriptionOverrideProvider = StateProvider.autoDispose.family<bool?, String>((ref, id) => null);
final videoDetailProvider = FutureProvider.autoDispose.family<VideoDetail, String>((ref, id) async {
  // 详情页数据量大、站点响应慢，保留住避免来回进出时重复加载。
  // 视频详情：进出播放页的间隔。
  keepAliveFor(ref, const Duration(minutes: 5));
  // 只依赖「登录 cookie」，不要 watch 整个 accountProvider。
  //
  // AccountController.build() 里有个 unawaited 的资料刷新（_refresh 会发网络请求
  // 拉用户资料），回来时 `state = AsyncData(next)`。以前这里直接 watch
  // accountProvider，于是那次刷新会连带让详情 provider 失效重建、退回 loading 态；
  // 而 video_page.dart 是 `ref.watch(videoDetailProvider).when(...)`，loading 分支
  // 会把整个播放器从树上摘掉 —— 表现就是「播放几秒后画面自动重新加载一遍」，
  // 那几秒正是资料请求的往返时间。
  //
  // 详情请求真正需要的只是 cookie（决定能否拿到登录态内容），而 _refresh 前后
  // cookie 并不变（它只更新 id / 昵称 / 头像这些资料字段），所以 select 出 cookie
  // 就够：资料刷新不再影响详情，登录 / 登出仍会正常触发重取。
  ref.watch(
    accountProvider.select((value) => value.valueOrNull?.cookie ?? ''),
  );
  // 只依赖「站点地址」这一个字段。
  //
  // 不能写成 await ref.watch(settingsProvider.future)：那等于依赖整个设置对象，
  // 改任何一项设置都会让详情重新加载，页面退回 loading 态、把播放器整个从树上摘掉，
  // 表现为「切超分辨率档位时画面变成加载中，声音却还在响」（旧播放器还在异步销毁）。
  // 同时只监听「站点地址」与「界面语言」两个会影响详情返回内容的字段
  // （官网依赖 `user_lang` Cookie 决定简/繁版本），避免切超分等其它设置误重建播放器。
  final target = await ref.watch(
    settingsProvider.selectAsync(
      (settings) => (baseUrl: settings.resolvedBaseUrl, language: settings.language),
    ),
  );
  return ref.watch(han1meRepositoryProvider).video(
    target.baseUrl,
    id,
    priority: RequestPriority.interactive,
  );
});

/// 悬停预览用的详情 provider：走独立的并发通道，不堵用户真正点进去的请求。
///
/// 与 [videoDetailProvider] 的区别只在并发通道（`preview: true`），数据与缓存，
/// 行为完全一样 —— 鼠标划过卡片时它先跑一遍，用户点进去时如果它已经完成，
/// 走的仍是这里的结果（同一个 provider 的 keepAlive 缓存）。
final hoverPreviewDetailProvider = FutureProvider.autoDispose.family<VideoDetail, String>((ref, id) async {
  keepAliveFor(ref, const Duration(minutes: 5));
  ref.watch(
    accountProvider.select((value) => value.valueOrNull?.cookie ?? ''),
  );
  final baseUrl = await ref.watch(settingsProvider.selectAsync((settings) => settings.resolvedBaseUrl));
  return ref.watch(han1meRepositoryProvider).video(baseUrl, id, preview: true);
});
