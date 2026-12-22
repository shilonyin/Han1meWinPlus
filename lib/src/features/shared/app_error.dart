import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../l10n/app_localizations.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../../data/remote/han1me_api.dart' show CloudflareChallengeException;
import '../../data/remote/network_exceptions.dart';
import '../settings/settings_pane_scope.dart';
import 'press_scale.dart';

/// 出错时贴在顶部的一条提示：左边说原因，右边给「重试」和「关闭」。
///
/// 不复用 [showAppToast]：那条是看一眼就走的（1.7 秒后自动消失、[IgnorePointer]
/// 不接点击），这里必须留住按钮让人点。也不用 `SnackBar`：它贴窗口最底、会跟右下角
/// 的浮动刷新按钮抢位置，而且要点掉才走。挂在 root overlay 上是因为出错的地方
/// 往往在滚动视图内部，那里没有合适的布局位置给一条横幅。
///
/// [onRetry] 为空时不画重试按钮（比如「分类加载失败」这类没法原地重试的）。
/// 返回一个可以手动收起的句柄，调用方想在页面切走时撤掉就调它。
VoidCallback? _activeErrorBarDismiss;

VoidCallback showAppErrorBar(
  BuildContext context,
  Object error, {
  VoidCallback? onRetry,
}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return () {};
  // 单槽位去重：同一时刻顶部只保留最新一条错误提示，避免连续失败叠罗汉。
  _activeErrorBarDismiss?.call();
  late final OverlayEntry entry;
  void remove() {
    if (identical(_activeErrorBarDismiss, remove)) {
      _activeErrorBarDismiss = null;
    }
    if (entry.mounted) entry.remove();
  }

  _activeErrorBarDismiss = remove;
  entry = OverlayEntry(
    builder: (_) =>
        _AppErrorBarHost(error: error, onRetry: onRetry, onDone: remove),
  );
  overlay.insert(entry);
  return remove;
}

/// 把异常翻成一句「该怎么办」。认不出来的返回 null —— 与其猜错，不如只显示原始信息。
///
/// 分档跟 `site_diagnostics_page` 的 `_suggestion` 保持一致（403 判 Cloudflare、
/// 5xx 判站点、DNS/连接判网络），免得同一个错误在诊断页和这里给出两种说法。
String? appErrorSuggestion(AppLocalizations l10n, Object error) {
  if (error is NetworkUnreachableException) {
    return l10n.networkUnreachableSuggestion;
  }
  if (error is CloudflareChallengeException) {
    // 硬封锁没有可点的挑战页，让用户去「完成验证」只会白试，直接说清是网络被拦。
    return error.blocked
        ? l10n.suggestionCloudflareBlocked
        : l10n.suggestionCloudflare;
  }
  if (error is DioException) {
    final code = error.response?.statusCode;
    if (code == 403) return l10n.suggestionCloudflare;
    if (code != null && code >= 500) return l10n.suggestionSite;
    return switch (error.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout ||
      DioExceptionType.connectionError => l10n.suggestionTimeout,
      _ => null,
    };
  }
  if (error is SocketException || error is HttpException) {
    return l10n.suggestionTimeout;
  }
  return null;
}

/// 错误该显示成什么标题；返回 null 表示没有更好的说法，直接用原始异常文本。
///
/// 只给「原始文本对用户毫无意义、但原因已经确定」的错误配标题 —— 目前就是
/// [NetworkUnreachableException]：它的 `toString()` 是调试串，直接上屏没人看得懂。
String? appErrorTitle(AppLocalizations l10n, Object error) {
  if (error is NetworkUnreachableException) {
    return l10n.networkUnreachableTitle;
  }
  return null;
}

/// 错误的正文行：有专用标题时给一句人话（含站点和候选数），否则回落到原始异常。
String appErrorBody(AppLocalizations l10n, Object error) {
  if (error is NetworkUnreachableException) {
    return l10n.networkUnreachableDetail(error.host, error.attempts);
  }
  return '$error';
}

/// 有没有「去网络设置」这条恢复路径可以给。
///
/// 只有候选地址全耗尽才需要用户动手改线路；Cloudflare 挑战、5xx 这些改代理没用，
/// 多给一个入口反而分散注意。
bool appErrorNeedsNetworkSettings(Object error) =>
    error is NetworkUnreachableException;

/// 按错误种类挑图标：网络类的用断网图标，其余用通用错误图标。
IconData appErrorIcon(Object error) {
  if (error is NetworkUnreachableException) return Symbols.wifi_off_rounded;
  if (error is CloudflareChallengeException) return Symbols.gpp_maybe_rounded;
  if (error is SocketException || error is HttpException) {
    return Symbols.wifi_off_rounded;
  }
  if (error is DioException) {
    return switch (error.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout ||
      DioExceptionType.connectionError => Symbols.wifi_off_rounded,
      _ => Symbols.error_outline_rounded,
    };
  }
  return Symbols.error_outline_rounded;
}

/// 跳到网络设置页。
///
/// 宽窗口必须进入设置分栏的网络分类，否则直接 push `/settings/network` 会把网络页
/// 当成独立页面构建，丢掉设置页的内容宽度和分栏约束。窄窗口没有分栏，继续打开
/// 独立网络页以保留返回按钮。
///
/// 用 `maybeOf` 而不是 `of`：这条错误态也会出现在没有 GoRouter 的测试/预览环境里，
/// 那里没有路由可跳，按钮就不该炸。
void _openNetworkSettings(BuildContext context) {
  final router = GoRouter.maybeOf(context);
  if (router == null) return;
  if (MediaQuery.sizeOf(context).width >= settingsPaneMinWidth) {
    router.go('/settings?pane=network');
  } else {
    router.push('/settings/network');
  }
}

/// 整页错误态：内容区加载失败、且没有旧数据可显示时占满整块区域。
///
/// 三处调用点（首页 / 搜索 / 漫画）原先各写了一份几乎一样的实现，其中两份靠
/// `'$error'.contains('Cloudflare')` 判断要不要给「完成验证」的入口 —— 文案一改
/// 就会静默失效，这里改用类型判断。
class AppErrorView extends StatelessWidget {
  const AppErrorView({
    super.key,
    required this.error,
    this.onRetry,
    this.onCloudflareVerified,
  });

  final Object error;
  final VoidCallback? onRetry;
  final Future<void> Function()? onCloudflareVerified;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final suggestion = appErrorSuggestion(l10n, error);
    final title = appErrorTitle(l10n, error);
    // 硬封锁（`Attention Required!`）不给「完成验证」入口：那种 403 根本不返回挑战页，
    // 用户点进去只会看到一个没有可点内容的页面，白跑一趟。
    final needsChallenge = switch (error) {
      CloudflareChallengeException(blocked: false) =>
        onCloudflareVerified != null,
      _ => false,
    };
    final needsNetworkSettings = appErrorNeedsNetworkSettings(error);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(appErrorIcon(error), size: 56, color: colorScheme.error),
            const SizedBox(height: 16),
            if (title case final heading?) ...[
              Text(
                heading,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
            ],
            Text(
              appErrorBody(l10n, error),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
            if (suggestion case final text?) ...[
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Text(
                  '${l10n.suggestionLabel}：$text',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                if (onRetry case final retry?)
                  PressScale(
                    child: FilledButton(
                      onPressed: retry,
                      child: Text(l10n.retry),
                    ),
                  ),
                if (needsChallenge)
                  PressScale(
                    child: TextButton(
                      onPressed: onCloudflareVerified,
                      child: Text(l10n.completeCloudflareVerification),
                    ),
                  ),
                if (needsNetworkSettings)
                  PressScale(
                    child: TextButton.icon(
                      onPressed: () => _openNetworkSettings(context),
                      icon: const Icon(
                        Symbols.settings_ethernet_rounded,
                        size: 18,
                      ),
                      label: Text(l10n.openNetworkSettings),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 顶部那条提示的本体：滑入 + 淡入，6 秒后自己收起（比 toast 久，因为要留时间点重试）。
class _AppErrorBarHost extends StatefulWidget {
  const _AppErrorBarHost({
    required this.error,
    required this.onRetry,
    required this.onDone,
  });

  final Object error;
  final VoidCallback? onRetry;
  final VoidCallback onDone;

  @override
  State<_AppErrorBarHost> createState() => _AppErrorBarHostState();
}

class _AppErrorBarHostState extends State<_AppErrorBarHost>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AppMotion.standard,
  );
  late final Animation<Offset> _slide =
      Tween<Offset>(
        begin: const Offset(0, -0.6),
        end: Offset.zero,
      ).animate(CurveTween(curve: AppMotion.settle).animate(_controller));
  Timer? _timer;
  var _closing = false;

  @override
  void initState() {
    super.initState();
    _controller.forward();
    // 有无按钮给的时间不一样：能重试的多留一会儿，纯告知的早点让路。
    _timer = Timer(Duration(seconds: widget.onRetry == null ? 4 : 8), _dismiss);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller.duration = motionDuration(context, AppMotion.standard);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _dismiss() async {
    if (_closing) return;
    _closing = true;
    _timer?.cancel();
    await _controller.reverse();
    if (!mounted) return;
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final suggestion = appErrorSuggestion(l10n, widget.error);
    return Positioned(
      // 避开 64px 高的顶部导航栏，不遮挡导航项与窗口按钮。
      top: 72,
      left: 0,
      right: 0,
      child: SafeArea(
        child: SlideTransition(
          position: _slide,
          child: FadeTransition(
            opacity: _controller,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Material(
                    color: colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    clipBehavior: Clip.antiAlias,
                    elevation: 3,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Icon(
                              appErrorIcon(widget.error),
                              size: 20,
                              color: colorScheme.onErrorContainer,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  appErrorTitle(l10n, widget.error) ??
                                      appErrorBody(l10n, widget.error),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: colorScheme.onErrorContainer,
                                  ),
                                ),
                                if (suggestion case final text?)
                                  Text(
                                    text,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colorScheme.onErrorContainer
                                          .withValues(alpha: 0.78),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (widget.onRetry case final retry?)
                            PressScale(
                              child: TextButton(
                                onPressed: () {
                                  _dismiss();
                                  retry();
                                },
                                child: Text(
                                  l10n.retry,
                                  style: TextStyle(
                                    color: colorScheme.onErrorContainer,
                                  ),
                                ),
                              ),
                            ),
                          PressScale(
                            child: IconButton(
                              tooltip: l10n.close,
                              visualDensity: VisualDensity.compact,
                              onPressed: _dismiss,
                              icon: Icon(
                                Symbols.close_rounded,
                                size: 18,
                                color: colorScheme.onErrorContainer,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
