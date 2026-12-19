import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:collection/collection.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../core/loading_indicators.dart';
import 'package:window_manager/window_manager.dart';

import '../../l10n/app_localizations.dart';
import '../core/app_logger.dart';
import '../core/app_notifications.dart';
import '../data/han1me_repository.dart';
import '../data/remote/network_diagnostics.dart';
import '../core/cast_receiver.dart';
import '../core/deep_link.dart';
import '../core/developer_mode.dart';
import '../core/global_hotkeys.dart';
import '../core/platform_service.dart';
import '../core/settings.dart';
import '../core/system_tray.dart';
import '../core/video_player_shutdown.dart';
import '../core/window_backdrop.dart';
import '../data/local/update_installer.dart';
import '../data/remote/update_checker.dart';
import '../features/navigation/exit_coordinator.dart';
import '../features/video/floating_player.dart';
import '../features/settings/settings_controller.dart';
import '../core/app_dialog.dart';
import '../features/shared/press_scale.dart';
import '../features/shared/release_notes_view.dart';

class AppStartupEffects extends ConsumerStatefulWidget {
  const AppStartupEffects({
    super.key,
    required this.navigatorKey,
    required this.router,
    required this.exitCoordinator,
    required this.child,
    this.initialLink,
    this.previewRoute,
  });

  final GlobalKey<NavigatorState> navigatorKey;

  /// 路由实例：跳转到某个页面用它，而不是 `context.push`。
  ///
  /// 为什么不能拿 navigatorKey 的 context 去 push：`/settings` 是
  /// `StatefulShellRoute` 的一个 branch，页面由 `AppShell` 承载（导航栏 + 顶栏）。
  /// root navigator 的 context 在 shell **外面**，从那里 push 会绕过 shell 直接
  /// 在 root 层叠页面 —— 表现就是「跳过去了但导航栏和顶栏都没了」。
  final GoRouter router;
  final AppExitCoordinator exitCoordinator;
  final Widget child;

  /// 由 `han1me://` scheme 唤起时带来的链接（命令行参数解析得到），null 表示正常启动。
  final Uri? initialLink;

  /// 开发用 `--preview=<路由>` 指定的页面，null 表示正常启动。
  final Uri? previewRoute;

  @override
  ConsumerState<AppStartupEffects> createState() => _AppStartupEffectsState();
}

class _AppStartupEffectsState extends ConsumerState<AppStartupEffects> {
  var _checkedForUpdate = false;
  var _appliedPrivacySettings = false;
  late final AppLifecycleListener _lifecycleListener;

  /// 窗口材质下发器：串行、去重、失败重试都在它里面（见 [WindowBackdropController]）。
  final _backdrop = WindowBackdropController();

  /// 主站连通性自检只跑一次：重复提示同一个故障对用户没有增量信息。
  var _checkedSite = false;

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(
      onExitRequested: _handleExitRequest,
      onStateChange: (state) {
        if (state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden) {
          unawaited(VideoPlayerShutdown.pauseAllExceptPip());
        }
      },
    );
    ref.listenManual(settingsProvider, (previous, next) {
      final settings = next.valueOrNull;
      if (settings == null) return;
      // 开发者模式是全局标志：底层封面组件读不到 provider，由这里单向同步。
      // 独立播放窗口不挂 AppStartupEffects，它在 main.dart 的
      // _runPlayWindow 里另外同步一次。
      developerMode.value = settings.developerMode;
      if (settings.autoUpdate && !_checkedForUpdate) {
        _checkedForUpdate = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          // 帧回调是**延迟执行**的：调度与执行之间这个 State 可能已经销毁
          // （启动阶段重建、热重载、窗口切换都会）。`_checkForUpdate` 一进去就
          // `ref.read`，销毁后调用会抛 `Bad state: Cannot use "ref" after the
          // widget was disposed` —— 实测每次启动都在日志里留一条未捕获异常。
          if (!mounted) return;
          unawaited(_checkForUpdate(settings.useUpdateMirror));
        });
      }
      if (!_appliedPrivacySettings) {
        _appliedPrivacySettings = true;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          await PlatformService.setHideFromRecents(settings.hideFromRecents);
          await PlatformService.setEmergencyExit(settings.emergencyExitEnabled);
        });
      }
      // 托盘：开关或界面语言变化时重建（菜单文案要跟着语言走）。
      final previousSettings = previous?.valueOrNull;
      if (previousSettings == null ||
          previousSettings.minimizeToTray != settings.minimizeToTray ||
          previousSettings.language != settings.language) {
        _applyTraySettings(settings);
      }
      // 通知开关与文案（文案取自当前语言，语言变了要跟着换）。
      AppNotifications.enabled = settings.notificationsEnabled;
      final l10n = AppLocalizations.of(
        widget.navigatorKey.currentContext ?? context,
      );
      if (l10n != null) {
        AppNotifications.texts = NotificationTexts(
          downloadComplete: l10n.downloadComplete,
          updateAvailable: l10n.updateAvailable,
        );
      }
      // 全局热键：开关或键位表变化时重注册（改键即时生效）。
      if (previousSettings == null ||
          previousSettings.globalHotkeysEnabled !=
              settings.globalHotkeysEnabled ||
          !const DeepCollectionEquality().equals(
            previousSettings.hotkeyBindings,
            settings.hotkeyBindings,
          )) {
        unawaited(
          GlobalHotkeys.setEnabled(
            settings.globalHotkeysEnabled,
            settings.hotkeyBindings,
          ),
        );
      }
      if (previousSettings == null ||
          previousSettings.dlnaReceiverEnabled !=
              settings.dlnaReceiverEnabled) {
        unawaited(
          CastReceiver.instance.setEnabled(settings.dlnaReceiverEnabled),
        );
      }
      // 窗口材质：开关或明暗主题变化时重新应用（Mica / Acrylic 要跟着深浅色走）。
      if (previousSettings == null ||
          previousSettings.windowBackdrop != settings.windowBackdrop ||
          previousSettings.themeMode != settings.themeMode ||
          previousSettings.amoledMode != settings.amoledMode) {
        _applyWindowBackdrop(settings);
      }
    }, fireImmediately: true);
    CastReceiver.instance.incoming.addListener(_onCastIncoming);
    final link = widget.initialLink;
    if (link != null) {
      // 等首页那一栈建好再跳，否则 navigator 还没挂载、push 会被丢掉。
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _openInitialLink(link),
      );
    }
    // 开发用 `--preview=<路由>`：启动后直接落到指定页面（逐页截图比对设计稿用）。
    // 它和深链走同一条「首帧之后再跳」的路径，理由一样：navigator 还没挂载时
    // `pushReplacement` 会被吞掉。两者同时存在时以预览为准 —— 预览是开发者显式
    // 指定的，不该被系统唤起盖掉。
    final preview = widget.previewRoute;
    if (preview != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _openPreviewRoute(preview),
      );
    }
  }

  Future<void> _openPreviewRoute(Uri route) async {
    await Future<void>.delayed(const Duration(milliseconds: 120));
    if (!mounted) return;
    DeepLink.openPreview(route, widget.navigatorKey);
  }

  /// 手机投屏推片：接收端只是把消息转出来，开页面交给路由。
  /// 投屏页已经开着时不再 push（同一页里自己换源）。
  void _onCastIncoming() {
    final item = CastReceiver.instance.incoming.value;
    if (item == null || CastReceiver.instance.pageOpen) return;
    final context = widget.navigatorKey.currentContext;
    if (context == null) return;
    context.push('/cast', extra: item);
  }

  Future<void> _openInitialLink(Uri link) async {
    await Future<void>.delayed(const Duration(milliseconds: 120));
    if (!mounted) return;
    DeepLink.open(link, widget.navigatorKey);
  }

  /// 启动自检：主站连不上时给一句可执行的提示。
  ///
  /// 没有它，代理配错或节点全挂时用户只会看到「分区是空的」，分不清是内容没了还是网络坏了。
  /// 实测直连 hanime1.com 要白等 21 秒才超时，日志里刷满超时，界面却没有任何反馈。
  /// 这里走 [NetworkDiagnostics.checkConnectivity]，与真实加载同一条网络路径。
  /// 代理模式、内置 Hosts、DoH 都一致，所以结论不会和实际表现打架。
  ///
  /// 弹窗是**居中的对话框**，不是底部 SnackBar：底部长条只能放一个操作、关不掉、
  /// 12 秒后自己消失，用户还没看清就没了；居中弹窗能同时给「重新连接」和「打开网络设置」，
  /// 并且必须由用户关掉。
  Future<void> _checkSiteReachable() async {
    final settings = ref.read(settingsProvider).valueOrNull;
    if (settings == null) return;
    final result = await _probeSite(settings.baseUrl);
    if (!mounted || result == null) return;
    // 三种失败要说不同的话：真连不上（网络/代理问题）、被 Cloudflare 硬封锁
    // （出口 IP 被拒，不提供验证入口）与需要安全验证（网络是通的，可重试验证或换 IP）。
    AppLogger.instance.warning(
      result.hardBlocked
          ? '当前网络出口被 Cloudflare 硬封锁（${result.error}），提示更换节点或切换直连'
          : result.blocked
          ? '主站被拦截（${result.error}），提示用户验证'
          : '主站连不上（${result.error}），提示用户检查代理',
      tag: 'startup',
    );
    await _showUnreachableDialog(result);
  }

  /// 探一次主站。连得上返回 null，否则返回失败原因。
  ///
  /// 单独抽出来是为了让弹窗里的「重新连接」能再跑一次同一条检测路径。
  Future<({String error, bool blocked, bool hardBlocked})?> _probeSite(String baseUrl) async {
    final result = await NetworkDiagnostics(
      http: ref.read(han1meHttpClientProvider),
      siteUrl: baseUrl,
      hasAccount: false,
    )
        .checkConnectivity()
        // 自检不该拖住提示：超过 12 秒就按连不上处理，用户不必等满底层超时。
        .timeout(
          const Duration(seconds: 12),
          onTimeout: () => const DiagnosticResult(
            kind: DiagnosticKind.connectivity,
            status: DiagnosticStatus.fail,
            error: 'timeout',
          ),
        );
    if (result.status == DiagnosticStatus.ok) return null;
    return (
      error: result.error ?? result.statusCode?.toString() ?? 'unknown',
      blocked: result.status == DiagnosticStatus.blocked,
      hardBlocked: result.hardBlocked,
    );
  }

  /// 「连不上主站 / 主站被拦截 / 网络出口被硬封锁」的居中弹窗。
  ///
  /// [error] 是这次失败的原因，显示在正文里，方便用户判断是代理、DNS 还是超时。
  /// [hardBlocked] 为真时说明当前出口 IP 已被 Cloudflare 直接拒绝，不再提供验证入口；
  /// [blocked] 为真时是常规 Cloudflare 安全验证，网络是通的，可重连或换出口。
  /// 「重新连接」关掉弹窗后重跑检测，还失败就再弹一次。
  Future<void> _showUnreachableDialog(
    ({String error, bool blocked, bool hardBlocked}) result,
  ) async {
    // 本组件是透传容器（`build` 直接返回 `widget.child`），自己的 `context` 里
    // **没有 Navigator** —— 拿它去 `showDialog` 会让 `Navigator.of` 抛
    // 「Null check operator used on a null value」（2026-12-12 的日志里就是这条）。
    // 必须走 navigatorKey，同文件第 116 / 185 行的做法。
    final navigatorContext = widget.navigatorKey.currentContext;
    if (navigatorContext == null || !navigatorContext.mounted) return;
    final l10n = AppLocalizations.of(navigatorContext)!;
    final title = result.hardBlocked
        ? l10n.siteHardBlockedTitle
        : result.blocked
        ? l10n.siteBlockedTitle
        : l10n.siteUnreachableTitle;
    final message = result.hardBlocked
        ? l10n.siteHardBlockedDialog(result.error)
        : result.blocked
        ? l10n.siteBlockedDialog(result.error)
        : l10n.siteUnreachableDialog(result.error);
    await showAppDialog<void>(
      context: navigatorContext,
      // 点遮罩不关闭：这是需要用户处理的状态，误触一下就消失等于没提示。
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          PressScale(
            child: TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(l10n.close),
            ),
          ),
          PressScale(
            child: TextButton(
              onPressed: () {
                Navigator.pop(dialogContext);
                // 跳 `/settings?pane=network` 而不是 `/settings/network`：后者是
                // **根路由**（与 `/login` 同级），页面不在 AppShell 里，跳过去
                // 导航栏和顶栏都没了。`/settings` 才是 shell 的 branch，
                // `?pane=` 让它直接落在网络分类（见 SettingsPage.initialPane）。
                widget.router.push('/settings?pane=network');
              },
              child: Text(l10n.siteUnreachableAction),
            ),
          ),
          PressScale(
            child: FilledButton(
              onPressed: () {
                Navigator.pop(dialogContext);
                unawaited(_checkSiteReachable());
              },
              child: Text(l10n.retry),
            ),
          ),
        ],
      ),
    );
  }
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_checkedSite) {
      _checkedSite = true;
      // 首帧之后再查：网络栈与 provider 都要先就绪，提前发请求只会白白超时一次。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_checkSiteReachable());
      });
    }
    // 系统深浅色变化（`themeMode = system`）时窗口材质要跟着换。
    //
    // 这里读 [MediaQuery.platformBrightnessOf] 是为了**注册依赖**，值本身不用
    // —— 真正的亮度由 [AppSettings.effectiveBrightness] 推导。刻意不读
    // `Theme.of(context)`：MaterialApp 用 AnimatedTheme 包主题，它的新值要等
    // 动画 tick 之后才生效，在这里读可能仍是切换前的旧亮度。
    //
    // 用户手动切 `themeMode` 时 MediaQuery 不变、这里收不到通知，那条路径由
    // settingsProvider 的回调覆盖（fireImmediately + 变化时触发），两者互补。
    MediaQuery.platformBrightnessOf(context);
    final settings = ref.read(settingsProvider).valueOrNull;
    if (settings != null) {
      developerMode.value = settings.developerMode;
      _applyWindowBackdrop(settings);
    }
  }

  @override
  void dispose() {
    CastReceiver.instance.incoming.removeListener(_onCastIncoming);
    _lifecycleListener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;

  /// 托盘菜单文案取自当前本地化，而 [AppLocalizations] 需要 context；
  /// 首帧之前 `navigatorKey.currentContext` 还是空的，所以推到首帧之后再应用。
  void _applyTraySettings(AppSettings settings) {
    if (!SystemTray.isSupported) return;
    final context = widget.navigatorKey.currentContext;
    if (context == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _applyTraySettings(settings);
      });
      return;
    }
    final l10n = AppLocalizations.of(context);
    if (l10n == null) return;
    unawaited(
      SystemTray.setEnabled(
        settings.minimizeToTray,
        tooltip: l10n.appTitle,
        showLabel: l10n.trayShowWindow,
        exitLabel: l10n.trayExit,
        beforeHide: exitMiniWindow,
        beforeExit: () => VideoPlayerShutdown.prepareForExit(ref),
      ),
    );
  }

  /// 读取窗口聚焦状态；读不到（非桌面端 / 插件异常）就当作在前台，走界面弹窗。
  Future<bool> _isWindowFocused() async {
    try {
      await windowManager.ensureInitialized();
      return await windowManager.isFocused();
    } catch (_) {
      return true;
    }
  }

  /// 材质的深浅由**实际生效的**主题决定：`system` 模式跟系统走，其余按用户选择。
  ///
  /// 用 [AppSettings.effectiveBrightness] 推导，而不是读 `Theme.of(context)`：
  /// provider 的回调早于 widget 重建，那时 `Theme.of` 还是切换前的亮度 ——
  /// 从深色切回浅色时会把 Mica 留在深色上，浅色半透明的表面盖在深色材质上，
  /// 侧栏与标题栏就整片发灰（AMOLED 只是把半透明表面调得更明显）。
  void _applyWindowBackdrop(AppSettings settings) {
    if (!WindowBackdropEffect.isSupported) return;
    final platformBrightness =
        WidgetsBinding.instance.platformDispatcher.platformBrightness;
    final dark =
        settings.effectiveBrightness(platformBrightness) == Brightness.dark;
    // 去重、串行、失败重试都在控制器里；[didChangeDependencies] 反复触发也不会
    // 重复打扰 DWM。
    unawaited(_backdrop.request(settings.windowBackdrop, dark: dark).catchError((Object error) {
      AppLogger.instance.warning('窗口材质下发失败: $error', tag: 'backdrop');
    }));
  }

  Future<AppExitResponse> _handleExitRequest() async {
    if (widget.exitCoordinator.consumeBranchBackHandled()) {
      return AppExitResponse.cancel;
    }
    final context = widget.navigatorKey.currentContext;
    if (context == null) return AppExitResponse.cancel;
    if (!await widget.exitCoordinator.confirmExit(context)) {
      return AppExitResponse.cancel;
    }
    if (!mounted) return AppExitResponse.cancel;
    await VideoPlayerShutdown.prepareForExit(ref);
    if (PlatformService.isDesktop) return AppExitResponse.exit;
    await PlatformService.minimizeApp();
    return AppExitResponse.cancel;
  }

  Future<void> _checkForUpdate(bool useUpdateMirror) async {
    final update = await ref.read(updateCheckerProvider).check();
    if (!mounted || update == null) return;
    // 窗口没在前台（比如收在托盘里）时界面弹窗没人看，改用系统通知。
    final focused = await _isWindowFocused();
    if (!focused) {
      await AppNotifications.updateAvailable(update.tagName);
      return;
    }
    final context = widget.navigatorKey.currentContext;
    // 上面查窗口焦点是异步的：回来时这个 State 可能已经销毁，此时弹窗没人看得见。
    if (context == null || !context.mounted) return;
    final l10n = AppLocalizations.of(context)!;
    await showAppDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.newVersionAvailable(update.tagName)),
        // body 是 Markdown，原先直接当纯文本显示，标题、条目、表格的层级全丢，
        // SHA256 的 64 位长串还会把版面撑乱。结构化渲染与降级见 ReleaseNotesBody。
        content: ReleaseNotesBody(
          body: update.body,
          fallbackText: update.downloadUrl.isEmpty
              ? l10n.noInstallableApk
              : l10n.newVersionReleased,
        ),
        actions: [
          PressScale(
            child: TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(l10n.later),
            ),
          ),
          PressScale(
            child: FilledButton(
              onPressed: update.downloadUrl.isEmpty
                  ? null
                  : () async {
                      Navigator.pop(dialogContext);
                      await _installUpdate(
                        context,
                        update.downloadUrl,
                        useUpdateMirror,
                        expectedSha256: update.sha256,
                      );
                    },
              child: Text(l10n.updateNow),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _installUpdate(
    BuildContext context,
    String url,
    bool useMirror, {
    String? expectedSha256,
  }) async {
    if (url.isEmpty) return;
    await showAppDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _StartupUpdateDownload(
        url: url,
        useMirror: useMirror,
        expectedSha256: expectedSha256,
      ),
    );
  }
}

class _StartupUpdateDownload extends StatefulWidget {
  const _StartupUpdateDownload({
    required this.url,
    required this.useMirror,
    this.expectedSha256,
  });

  final String url;
  final bool useMirror;
  final String? expectedSha256;

  @override
  State<_StartupUpdateDownload> createState() => _StartupUpdateDownloadState();
}

class _StartupUpdateDownloadState extends State<_StartupUpdateDownload> {
  double? _progress;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _download();
  }

  Future<void> _download() async {
    try {
      await UpdateInstaller(Dio()).downloadAndInstall(widget.url, (value) {
        if (mounted) setState(() => _progress = value);
      }, useMirror: widget.useMirror, expectedSha256: widget.expectedSha256);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(AppLocalizations.of(context)!.downloadingUpdate),
    content: _error == null
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              M3ELinearProgressIndicator(value: _progress),
              const SizedBox(height: 12),
              Text(
                _progress == null
                    ? AppLocalizations.of(context)!.connecting
                    : '${(_progress! * 100).toStringAsFixed(0)}%',
              ),
            ],
          )
        : Text(AppLocalizations.of(context)!.updateFailed(_error.toString())),
    actions: _error == null
        ? null
        : [
            PressScale(
              child: TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(AppLocalizations.of(context)!.close),
              ),
            ),
          ],
  );
}
