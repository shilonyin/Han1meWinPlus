import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import 'player_overlay_surface.dart';
import 'player_wheel_guard.dart';

const double playerMenuRowHeight = 40;
const double _panelInset = 6;

/// MenuAnchor 负责定位，底色、描边与模糊由整组菜单共用的浮层绘制。
MenuStyle playerMenuPanelStyle({AlignmentGeometry? alignment}) => MenuStyle(
  alignment: alignment,
  padding: const WidgetStatePropertyAll(EdgeInsets.zero),
  backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
  shadowColor: const WidgetStatePropertyAll(Colors.transparent),
  surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
  elevation: const WidgetStatePropertyAll(0),
  shape: const WidgetStatePropertyAll(RoundedRectangleBorder()),
);

/// 整组菜单作为单个子节点交给 MenuAnchor。长列表在磨砂层内部滚动，圆角保持固定。
List<Widget> playerMenuPanel(
  List<Widget> children, {
  double radius = AppRadius.lg,
  EdgeInsetsGeometry padding = const EdgeInsets.all(_panelInset),
  double? maxHeight,
  bool? swallowScroll,
}) {
  // 只有内容真的会滚动时才需要拦：不滚的面板（音量、倍速这类）原本就没有
  // 可滚区域，滚轮一直是调音量的，保持原样。
  final swallow = swallowScroll ?? (maxHeight != null);
  final column = IntrinsicWidth(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );
  final content = maxHeight == null
      ? column
      : ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: SingleChildScrollView(primary: false, child: column),
        );

  final panel = PlayerOverlaySurface(
    dense: true,
    radius: radius,
    padding: padding,
    child: content,
  );
  // 菜单位于独立 Overlay。所有面板都需要登记以保持控制条可见，
  // 可滚动面板还要在滚到边界时拦住滚轮，防止意外调整音量。
  return [
    PlayerWheelGuardRegion(
      blocksWheel: swallow,
      child: swallow
          ? Listener(onPointerSignal: _swallowScroll, child: panel)
          : panel,
    ),
  ];
}

/// 把子树占据的屏幕矩形登记进 [PlayerWheelGuard]。
///
/// 面板是插进 Overlay 的独立子树，只有在它自己的 `build` 之后才能拿到 `RenderBox` 的全局偏移；
/// 而打开动画期间位置和尺寸都还在变，所以每个已排版的帧都同步一次 —— 一次 `findRenderObject` 加一次 Map 写入，不 `setState`，不会自己触发新帧。
class PlayerWheelGuardRegion extends StatefulWidget {
  const PlayerWheelGuardRegion({
    required this.child,
    this.blocksWheel = true,
    super.key,
  });

  final Widget child;

  /// 是否连滚轮一起拦（面板里有滚动内容时为 true）。
  final bool blocksWheel;

  @override
  State<PlayerWheelGuardRegion> createState() => _PlayerWheelGuardRegionState();
}

class _PlayerWheelGuardRegionState extends State<PlayerWheelGuardRegion> {
  final Object _token = Object();

  @override
  void dispose() {
    PlayerWheelGuard.instance.remove(_token);
    super.dispose();
  }

  void _sync() {
    if (!mounted) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) {
      PlayerWheelGuard.instance.remove(_token);
      return;
    }
    PlayerWheelGuard.instance.update(
      _token,
      box.localToGlobal(Offset.zero) & box.size,
      blocksWheel: widget.blocksWheel,
    );
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
    final menu = MenuController.maybeOf(context);
    if (menu == null) return widget.child;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): menu.close},
      child: Focus(autofocus: true, skipTraversal: true, child: widget.child),
    );
  }
}

void _swallowScroll(PointerSignalEvent event) {
  if (event is! PointerScrollEvent) return;
  GestureBinding.instance.pointerSignalResolver.register(event, (resolved) {
    (resolved as PointerScrollEvent).respond(allowPlatformDefault: false);
  });
}

Widget _menuContent(
  BuildContext context,
  Set<WidgetState> states,
  Widget? child,
) => child!;

/// 选集里的当前集会禁用点击，选中颜色优先于禁用色。
ButtonStyle playerMenuItemStyle({Color? selectedColor}) => ButtonStyle(
  foregroundColor: WidgetStateProperty.resolveWith<Color>(
    (states) =>
        selectedColor ??
        (states.contains(WidgetState.disabled) ? Colors.white38 : Colors.white),
  ),
  // 菜单内部复用 TextButton，禁用普通文字链接的悬停划线和焦点外框。
  foregroundBuilder: _menuContent,
  backgroundBuilder: _menuContent,
  iconColor: WidgetStateProperty.resolveWith<Color>(
    (states) =>
        states.contains(WidgetState.disabled) ? Colors.white24 : Colors.white70,
  ),
  overlayColor: WidgetStateProperty.resolveWith(
    (states) => states.contains(WidgetState.focused)
        ? Colors.white.withValues(alpha: .12)
        : states.contains(WidgetState.hovered) ||
              states.contains(WidgetState.pressed)
        ? Colors.white.withValues(alpha: .07)
        : null,
  ),
  textStyle: WidgetStatePropertyAll(
    TextStyle(
      fontSize: 14,
      fontWeight: selectedColor == null ? FontWeight.w500 : FontWeight.w700,
      shadows: const [
        Shadow(color: Colors.black54, blurRadius: 3, offset: Offset(0, 1)),
      ],
    ),
  ),
  padding: const WidgetStatePropertyAll(
    EdgeInsets.symmetric(horizontal: 12, vertical: 8),
  ),
  // 高亮块比面板圆角小一档，贴着圆角边才不会切掉。
  shape: WidgetStatePropertyAll(
    RoundedRectangleBorder(borderRadius: AppRadius.all(AppRadius.sm)),
  ),
  minimumSize: const WidgetStatePropertyAll(Size(92, playerMenuRowHeight)),
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  visualDensity: VisualDensity.standard,
  animationDuration: AppMotion.quick,
);

/// 选中状态由字色和字重表达，同时保留读屏语义。
Widget playerMenuItem({
  required VoidCallback? onPressed,
  required Widget child,
  Widget? leadingIcon,
  bool selected = false,
  bool center = true,
}) => Semantics(
  selected: selected,
  child: Builder(
    builder: (context) => MenuItemButton(
      onPressed: onPressed,
      leadingIcon: leadingIcon,
      style: playerMenuItemStyle(
        selectedColor: selected ? playerSelectionColorOf(context) : null,
      ),
      child: center && leadingIcon == null ? Center(child: child) : child,
    ),
  ),
);

Widget playerSubmenu({
  required int rowIndex,
  required List<Widget> menuChildren,
  required Widget child,
}) => SubmenuButton(
  style: playerMenuItemStyle(),
  menuStyle: playerMenuPanelStyle(),
  // 二级菜单向侧面展开，顶部与父面板对齐，避免末行弹出的菜单压住底栏。
  alignmentOffset: Offset(
    _panelInset + 4,
    -_panelInset - rowIndex * playerMenuRowHeight,
  ),
  submenuIcon: const WidgetStatePropertyAll(
    Icon(Symbols.chevron_right_rounded, size: 18),
  ),
  menuChildren: playerMenuPanel(
    menuChildren,
    maxHeight: menuChildren.length > 5 ? 5 * playerMenuRowHeight : null,
  ),
  child: child,
);
