import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';
import '../../app/app_theme.dart';
import '../../core/app_motion.dart';
import '../../core/drag_band.dart';
import '../../core/window_chrome.dart';
import '../settings/settings_controller.dart';
import '../shared/app_top_bar.dart';
import '../shared/press_scale.dart';
import 'pip_overlay_controls.dart';

/// Height of the in-app title bar.
///
/// 主窗口「合并标题栏」之后，这条栏只铺一条可拖拽的窄带 + 右侧窗口按钮，
/// 锁标交给侧栏顶部。取 28：嵌在侧栏顶部留白带（12 + 28 + 4 = 44）的上沿里，
/// 右侧三个按钮就落在侧栏白底上、和锁标同一行，不额外占垂直空间。
/// 播放窗口用的是自己的 [playWindowTitleBarHeight]，不受这里影响。
const double appTitleBarHeight = 28;

/// 主窗口顶部那条带子的高度：与 [AppShell] 里那条顶部导航栏（64 高）同高。
///
/// 带子从窗口最上沿铺起，窗口按钮在带子里贴右、与带子等高。
/// 这个数必须与导航栏的高度一致，窗口按钮的图标和导航内容才会落在同一条水平线上。
///
/// [AppShell] 定义在另一个库里，这里引不到它的值，所以各写一份；
/// 导航栏换高度时，两处要一起改（非首页内容顶部让出的也是同一个数）。
const double _topNavBarBandHeight = 64;

/// 右上角三个窗口按钮占的宽度（46×3）连同余量。页面自己的顶栏（`AppTopBar`）
/// 要给这一段让位，否则右侧的操作按钮会被压在「关闭」底下点不到。
///
/// 与顶部导航栏给窗口按钮留的宽度一致（`AppTopNavBar` 的右侧留白）。
/// 它定义在另一个库里，这里引不到，所以各写一份；改一处要一起改。
const double _windowButtonsReserve = 150;

/// Draws the app's own title bar when the appearance settings ask for it, so
/// turning the system title bar off still leaves a draggable window with the
/// usual minimize / maximize / close buttons.
class AppWindowFrame extends ConsumerWidget {
  const AppWindowFrame({required this.child, this.titleBar, super.key});

  final Widget child;

  /// 换一条标题栏。独立播放窗口传 [PlayWindowTitleBar]——它比主窗口那条多出
  /// 「回到主界面 / 上下集 / 居中标题 / 置顶 / 画中画」，因为播放窗口没有导航壳，
  /// 用户只有这一条可操作。省略时用主窗口的 [AppTitleBar]。
  final Widget? titleBar;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final titleBarConfig = ref.watch(
      settingsProvider.select((async) {
        final s = async.valueOrNull;
        if (s == null) return null;
        return (
          useSystemTitleBar: s.useSystemTitleBar,
          seed: s.themeColor.seedColor(s.customThemeColor),
          amoled: s.amoledMode,
          variant: s.themeColor.schemeVariant,
        );
      }),
    );
    return ValueListenableBuilder<bool>(
      valueListenable: WindowChrome.visible,
      builder: (context, visible, _) {
        if (titleBarConfig == null || titleBarConfig.useSystemTitleBar) {
          return child;
        }
        return ListenableBuilder(
          listenable: Listenable.merge([
            WindowChrome.immersivePage,
            WindowChrome.darkOverlayChrome,
          ]),
          builder: (context, __) {
            // 沉浸播放舞台或顶部压暗浮层顶栏：窗口控制按钮切深色主题下的亮白前景，
            // 避免浅色主题里深色图标在暗底渐变上隐身。
            final darkChrome =
                WindowChrome.immersivePage.value ||
                WindowChrome.darkOverlayChrome.value;
            // 自定义标题栏自带配色（播放窗口那条是照参考实现的固定深色），
            // 不再套主题，免得被浅色主题叠成亮条。
            final darkChromeTheme = darkChrome && titleBar == null
                ? appTheme(
                    null,
                    titleBarConfig.seed,
                    brightness: Brightness.dark,
                    amoled: titleBarConfig.amoled,
                    variant: titleBarConfig.variant,
                    neutralSurfaces: true,
                  )
                : null;
            // 注意：这里的自定义标题栏**没有 Overlay 祖先**。
            //
            // AppWindowFrame 跑在 MaterialApp.builder 里，也就是包在 Navigator **外面**；
            // 而 Overlay 是每个 route 各自建在 Navigator **内部**。所以标题栏里**不要放
            // 依赖 Overlay 的组件**（Tooltip / PopupMenuButton / showMenu 等）：
            // 缺 Overlay 会抛「No Overlay widget found ... require an Overlay widget
            // ancestor」，整条标题栏被 RenderErrorBox（默认底色 0xF0C0C0C0，叠在深色上
            // 就是一块 (183,183,183) 灰块）顶掉。
            //
            // 曾经试过套一层 `Overlay.wrap(alwaysSizeToContent: true)` 来喂 Tooltip，
            // 但那条 Overlay 只有标题栏本身那么高，提示气泡往下弹就被裁掉半截（实测），
            // 所以改成不挂 Tooltip —— 图标按钮用悬停高亮表达状态，无障碍标签走 Semantics。
            // 若将来确实需要气泡/菜单，正确做法是把**整个 Column（标题栏 + 内容）**包进
            // Overlay，而不是只包标题栏。
            // 主窗口的顶部悬浮层：一条窄带负责拖窗口 / 双击最大化，右上角挂按钮。
            //
            // **拖拽带不能盖住下面的顶栏控件**：它与顶部导航栏等高（64）、
            // 位置也在 top: 0，整条盖住 logo、页签、搜索框、下载与头像。
            // 原来用 `GestureDetector` + `HitTestBehavior.translucent`：
            //   · 它的 `PanGestureRecognizer` 先进竞技场，鼠标移动 1px 就赢，
            //     下面导航按钮的 tap 被判 rejected —— 表现为「点不动」；
            //   · `onDoubleTap` 会 `hold` 住指针 300ms 等第二击，单击至少慢 300ms，
            //     300ms 内再点一次就变成双击 → 窗口最大化，而不是点中导航。
            // 现在改用 [Listener]（不进手势竞技场）自己判定：指针按下后移动超过
            // 阈值才调 `startDragging()`，不抢下面控件的 tap；双击最大化同样自己计时。
            //
            // 窗口按钮与这条带子等高，一起贴着窗口最上沿：按钮占满整条标题栏、
            // 图标垂直居中，和导航内容落在同一条水平线上。宽度仍是 46。
            // 三个窗口按钮是否露在右上角。要连内容一起监听：页面自己的顶栏
            // （AppTopBar）据此给右侧让位，只挂在按钮上的话内容那边不知道按钮收起了。
            return ValueListenableBuilder<bool>(
              valueListenable: WindowChrome.windowButtonsVisible,
              builder: (context, showButtons, _) {
                Widget overlayBar = titleBar ??
                    DragBand(
                      height: _topNavBarBandHeight,
                      child: Align(
                        alignment: Alignment.topRight,
                        // 阅读器会把这个置 false：只藏三个窗口按钮，
                        // 外面这层的拖拽窄带始终保留。
                        child: showButtons
                            ? const WindowTitleControls(
                                height: _topNavBarBandHeight,
                              )
                            : const SizedBox.shrink(),
                      ),
                    );
                if (darkChromeTheme != null) {
                  overlayBar = Theme(data: darkChromeTheme, child: overlayBar);
                }
                return ValueListenableBuilder<bool>(
                  valueListenable: WindowChrome.pipMode,
                  // 隐藏标题栏、进出画中画时，导航器和播放视图始终在同一子树。
                  builder: (context, pip, ___) => Stack(children: [
                    Positioned.fill(
                      child: WindowButtonsInset(
                        reserveRight: showButtons && visible && !pip ? _windowButtonsReserve : 0,
                        child: child,
                      ),
                    ),
                    Positioned(top: 0, left: 0, right: 0,
                      child: Offstage(offstage: !visible, child: overlayBar),
                    ),
                    if (visible && pip) const Center(child: PipOverlayControls()),
                  ]),
                );
              },
            );
          },
        );
      },
    );
  }
}

class AppTitleBar extends StatefulWidget {
  const AppTitleBar({super.key});

  @override
  State<AppTitleBar> createState() => _AppTitleBarState();
}

class _AppTitleBarState extends State<AppTitleBar> with WindowListener {
  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  // 最大化 / 还原状态由 [WindowTitleControls] 订阅，这里只保留监听以维持原有
  // 生命周期约定（避免 WindowListener 注册行为变化带来的副作用）。
  @override
  void onWindowMaximize() {}
  @override
  void onWindowUnmaximize() {}

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    // 主窗口把「锁标」交给侧栏顶部（见 _DesktopSidebar 的品牌锁标块），
    // 标题栏这里只铺一条**可拖拽的窄带**，右侧挂窗口按钮 —— 两行 logo 合成一行，
    // 省掉原来那条独立标题栏。整条透明、以悬浮层叠在内容之上，点击空白处穿透。
    //
    // 高度取 appTitleBarHeight（28）：与侧栏顶部留白带对齐，按钮就压在最右上角，
    // 和锁标同一水平线。宽度由 AppWindowFrame 控制（只占窗口按钮那段），
    // 所以这里用 Row 把按钮推到左端即可 —— 不要再塞 Expanded（Expanded 需要
    // 有界宽度，而外层是 Spacer 包着的只能收缩到内容宽度）。
    return Material(
      color: Colors.transparent,
      child: DragBand(
        // The window is frameless, so dragging and double clicking have to be
        // forwarded to the platform by hand.
        //
        // 用 [DragBand] 而不是 GestureDetector：这层包着三个窗口按钮，
        // GestureDetector 的 pan 鼠标移动 1px 就赢、onDoubleTap 还会把单击扣 300ms。
        height: appTitleBarHeight,
        child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ValueListenableBuilder<bool>(
                valueListenable: WindowChrome.windowButtonsVisible,
                builder: (context, showButtons, _) => showButtons
                    ? const WindowTitleControls()
                    : const SizedBox.shrink(),
              ),
              const SizedBox(width: 6),
              // 拖拽热区：按钮右侧留一截窄条让人能拖窗口 / 双击最大化。
              Semantics(
                label: l10n.appTitle,
                child: const SizedBox(width: 24, height: appTitleBarHeight),
              ),
            ],
        ),
      ),
    );
  }
}

/// 窗口的 最小化 / 最大化还原 / 关闭 三个按钮，主窗口标题栏与侧栏顶部共用。
///
/// 单拎出来是因为「合并标题栏」之后，按钮既要能挂在标题栏窄带里（默认），
/// 也要能挂进侧栏顶部那一行品牌锁标的右边；两处共用一个实现，别各画一套。
class WindowTitleControls extends StatefulWidget {
  const WindowTitleControls({this.height = appTitleBarHeight, super.key});

  /// 按钮高度，跟随所挂的那一行。
  final double height;

  @override
  State<WindowTitleControls> createState() => _WindowTitleControlsState();
}

class _WindowTitleControlsState extends State<WindowTitleControls> with WindowListener {
  var _maximized = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    WindowChrome.isMaximized().then((value) {
      if (mounted && value) setState(() => _maximized = true);
    });
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowMaximize() => _setMaximized(true);

  @override
  void onWindowUnmaximize() => _setMaximized(false);

  void _setMaximized(bool value) {
    if (mounted && value != _maximized) setState(() => _maximized = value);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _TitleBarButton(label: l10n.minimizeWindow, onPressed: WindowChrome.minimize, icon: Symbols.remove_rounded, iconSize: 18, height: widget.height),
        _TitleBarButton(
          label: _maximized ? l10n.restoreWindow : l10n.maximizeWindow,
          onPressed: WindowChrome.toggleMaximize,
          icon: _maximized ? Symbols.filter_none_rounded : Symbols.crop_square_rounded,
          iconSize: _maximized ? 16 : 15,
          height: widget.height,
        ),
        _TitleBarButton(label: l10n.close, onPressed: WindowChrome.close, icon: Symbols.close_rounded, iconSize: 18, height: widget.height, danger: true),
      ],
    );
  }
}

class _TitleBarButton extends StatefulWidget {
  const _TitleBarButton({required this.label, required this.onPressed, required this.icon, required this.iconSize, this.height = appTitleBarHeight, this.danger = false});

  final String label;
  final VoidCallback onPressed;
  final IconData icon;
  final double iconSize;
  final double height;
  final bool danger;

  @override
  State<_TitleBarButton> createState() => _TitleBarButtonState();
}

class _TitleBarButtonState extends State<_TitleBarButton> {
  static const _closeColor = Color(0xffc42b1c);
  var _hovered = false;
  var _focused = false;

  /// 键盘激活：Enter / Space 与鼠标点击同义（Windows 上按钮的通行约定）。
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey != LogicalKeyboardKey.enter &&
        event.logicalKey != LogicalKeyboardKey.space) {
      return KeyEventResult.ignored;
    }
    widget.onPressed();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    // 焦点态必须**自己画**：本组件是裸 GestureDetector（没有 InkWell 那层焦点高亮），
    // 而标题栏位于 MaterialApp.builder（Navigator 之外，没有 Overlay），所以既不能
    // 用 Tooltip 也不能用 InkWell 的水波纹。这里用主题色 12% 的底色 + 主题色图标
    // 表达"键盘现在停在这儿"，和鼠标悬停的灰底（8%）能区分开。
    // 浅色主题下白色图标在白底上看不见：按亮度切换前景与悬停底色（深色保持原样）。
    final dark = Theme.of(context).brightness == Brightness.dark;
    final baseFg = dark
        ? Colors.white.withValues(alpha: .85)
        : Colors.black.withValues(alpha: .78);
    final hoverBg = dark
        ? Colors.white.withValues(alpha: .12)
        : Colors.black.withValues(alpha: .08);
    final background = _focused
        ? colorScheme.primary.withValues(alpha: .12)
        : !_hovered
            ? Colors.transparent
            : widget.danger
                ? _closeColor
                : hoverBg;
    final foreground = _focused
        ? colorScheme.primary
        : widget.danger && _hovered
            ? Colors.white
            : baseFg;
    // 悬停底是图标后面的一个圆，不是铺满整块按钮的矩形。
    //
    // 按钮本身仍占 46×栏高（点击区域与系统窗口按钮一致，也方便点中），
    // 只是高亮画成 32 的圆 —— 矩形高亮在竖长的按钮上显得笨重，圆底更贴合图标。
    // 参考实现就是这个做法（`.winctl__btn::before` 是 `--control-sm: 32px` 的圆）。
    return Semantics(
      button: true,
      label: widget.label,
      child: Focus(
        canRequestFocus: true,
        onFocusChange: (value) => setState(() => _focused = value),
        onKeyEvent: _onKey,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: PressScale(
            isolateRepaint: false,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onPressed,
              child: SizedBox(
                width: 46,
                height: widget.height,
                child: Center(
                  child: AnimatedContainer(
                    duration: motionDuration(context, AppMotion.quick),
                    curve: AppMotion.settle,
                    width: _highlightSize,
                    height: _highlightSize,
                    decoration: BoxDecoration(
                      color: background,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(widget.icon, size: widget.iconSize, color: foreground),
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

/// 窗口按钮悬停/焦点高亮圆的直径：比图标（16~18）大一圈。
const double _highlightSize = 32;

