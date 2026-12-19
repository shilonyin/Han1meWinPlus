import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart';

import '../core/window_chrome.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:g1455/g1455.dart';

import '../../l10n/app_localizations.dart';
import '../core/app_scroll_behavior.dart';
import '../core/scroll_activity.dart';

import '../core/settings.dart';
import '../features/auth/app_lock_gate.dart';
import '../features/cache/download_request_listener.dart';
import '../features/navigation/exit_coordinator.dart';
import '../features/settings/settings_controller.dart';
import '../features/window/app_title_bar.dart';
import 'app_backdrop.dart';
import 'app_page_colors.dart';
import 'app_router.dart';
import 'app_theme.dart';
import 'startup_effects.dart';
import 'theme_transition.dart';

class Han1meApp extends ConsumerStatefulWidget {
  const Han1meApp({super.key, this.initialLink, this.previewRoute});

  /// scheme 唤起带来的链接，交给启动流程在首页栈就绪后跳转。
  final Uri? initialLink;

  /// 开发用 `--preview=<路由>`：启动后直接落在这个应用内页面上。
  ///
  /// 只在从命令行带该参数启动时非空；平时为 null，不进任何分支。
  /// 用途见 `DeepLink.previewFromArguments` —— 逐页截图比对设计稿。
  final Uri? previewRoute;

  @override
  ConsumerState<Han1meApp> createState() => _Han1meAppState();
}

class _Han1meAppState extends ConsumerState<Han1meApp> {
  late final AppExitCoordinator _exitCoordinator;
  late final AppRouter _appRouter;

  @override
  void initState() {
    super.initState();
    _exitCoordinator = AppExitCoordinator();
    _appRouter = AppRouter(_exitCoordinator);
  }

  @override
  void dispose() {
    _appRouter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider).value ?? AppSettings();
    // runner 启动时按系统偏好画了窗口边框；应用内可强制浅/深，两者相反时
    // 右侧会残留一圈异色描边。把实际主题同步过去，仅明暗变化时发一次。
    final themeName = settings.themeMode.name;
    final bool? appDark = themeName == 'dark'
        ? true
        : themeName == 'light'
            ? false
            : null;
    if (appDark != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        WindowChrome.syncWindowTheme(appDark);
      });
    }
    return DynamicColorBuilder(
      builder: (lightDynamic, darkDynamic) => MaterialApp.router(
        onGenerateTitle: (context) => AppLocalizations.of(context)!.appTitle,
        debugShowCheckedModeBanner: false,
        routerConfig: _appRouter.router,
        // `GlassHost`（g1455）：只服务它还剩下的那几个控件（开关、滑条、搜索框）。
        // 内容卡片、侧栏、顶栏的玻璃都已停用（决策见 `docs/ui-polish.md`），它们走主题
        // 自己的面。它必须挂在 navigator 之上，否则对话框 / 弹层里的控件找不到它。
        //
        // 外面再包一层 `ThemeTransition`：亮暗切换时把旧画面截下来淡出，避免配色
        // 插值路过中灰（理由见该组件说明）。它放在 `GlassHost` 之外，是为了让
        // `GlassHost` 的背景采样仍按原来的层级工作，不被截图边界切断。
        builder: (context, child) => DefaultTextStyle.merge(
          style: const TextStyle(decoration: TextDecoration.none),
          child: ThemeTransition(
          child: GlassHost(
            // 图集上限：不声明就是规格下限 4096（未识别硬件取 `GlassHardware.unmeasured`）。
            // Windows 走 ANGLE/D3D11，feature level 11_0 保证 16384 —— 声明真值总比
            // 拿规格下限当上限好（`glass_host.dart:705-714`）。
            maxTextureSide: 4096,
            // 内容是可滚动列表与封面图 → 声明为富背景，标签按最坏情况挑色。
            richBackdrop: true,
            // 玻璃背后的平均底色：直接取页面底色（`AppPageColors`，即 g1455 演示站的
            // 两个主题底色）。它同时决定「不透明档拿什么填色」和「玻璃上的文字挑黑还是白」，
            // 所以必须和 `AppBackdrop` 真正画出来的那一层同源 —— 两处各写一个值，
            // 就会出现「按 A 色挑文字、实际画在 B 色上」这类判定与实际不符的问题。
            backdrop: AppPageColors.of(Theme.of(context).brightness),
            child: BackdropGroup(
              child: AppBackdrop(
                // AMOLED 要的是纯黑省电，铺渐变就白搭了；深色下也只在非 AMOLED 时启用。
                enabled:
                    !(settings.amoledMode &&
                        Theme.of(context).brightness == Brightness.dark),
                // 开着窗口材质时几乎不铺底色：系统已经把 Mica / Acrylic 画在
                // 窗口底下，我们这层不透明画布会把材质整个盖住 —— 之前给到
                // .78 不透明，只剩 22% 能透上来，主窗口看着像「没生效」，
                // 只有自带磨砂的弹窗才显出效果。留极淡一层只为稳住文字对比度。
                // 纯色模式则铺满，否则背景又变回一片没有色调的灰白。
                // 浅色主题铺满不透明画布：窗口材质（Mica/Acrylic）会把桌面壁纸
                // 混进内容区，呈现随壁纸变化的灰蓝，和纯色 hero 拼出一条边界。
                // 深色主题仍保留原来的材质透视（.12）。
                opacity: settings.windowBackdrop == WindowBackdrop.none ||
                        Theme.of(context).brightness == Brightness.light
                    ? 1
                    : .12,
                child: AppWindowFrame(
                  child: AppStartupEffects(
                    navigatorKey: _appRouter.navigatorKey,
                    router: _appRouter.router,
                    exitCoordinator: _exitCoordinator,
                    initialLink: widget.initialLink,
                    previewRoute: widget.previewRoute,
                    child: DownloadRequestListener(
                      // 独立播放窗口投进来的下载意图由主窗口执行（见该组件说明）。
                      navigatorKey: _appRouter.navigatorKey,
                      child: MediaQuery(
                        data: MediaQuery.of(context).copyWith(
                          textScaler: TextScaler.linear(settings.textScale),
                        ),
                        child: AppLockGate(
                          child: NotificationListener<ScrollNotification>(
                            onNotification: (notification) {
                              ScrollActivityTracker.note();
                              return false;
                            },
                            child: child ?? const SizedBox.shrink(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        ),
        scrollBehavior: const AppScrollBehavior(),
        locale: switch (settings.language) {
          AppLanguage.system => null,
          AppLanguage.simplifiedChinese => const Locale('zh'),
          AppLanguage.traditionalChinese => const Locale('zh', 'TW'),
          AppLanguage.english => const Locale('en'),
        },
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        themeMode: settings.materialThemeMode,
        // 主题本身的切换保持瞬时：整套配色在深/浅之间插值时，页面、卡片、文字会一起
        // 变成发灰的中间色（看起来像蒙了一层）。
        // 注意：`themeAnimationDuration` 的**默认值是 200ms**（kThemeAnimationDuration），
        // 所以「不写这个参数」并不等于关掉动画 —— 必须显式给 Duration.zero。
        //
        // 想要过渡效果不能用这个参数调大时长，那只会把中灰那段放慢。真正的过渡
        // 由外层 `ThemeTransition` 做：截下旧画面盖在新画面上淡出，中途任何一帧都是
        // 两个完整画面按比例混合，不经过灰。
        themeAnimationDuration: Duration.zero,
        theme: appTheme(
          settings.useMonetColors ? lightDynamic : null,
          settings.themeColor.seedColor(settings.customThemeColor),
          variant: settings.themeColor.schemeVariant,
          neutralSurfaces: settings.themeColor.neutralSurfaces,
          backdrop: settings.windowBackdrop,
        ),
        darkTheme: appTheme(
          settings.useMonetColors ? darkDynamic : null,
          settings.themeColor.seedColor(settings.customThemeColor),
          brightness: Brightness.dark,
          amoled: settings.amoledMode,
          variant: settings.themeColor.schemeVariant,
          neutralSurfaces: settings.themeColor.neutralSurfaces,
          backdrop: settings.windowBackdrop,
        ),
      ),
    );
  }
}
