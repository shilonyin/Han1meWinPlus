import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../shared/press_scale.dart';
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
  // 单色主题的选中和普通文字同为白色，鼠标移开后仍要看得出当前档位。
  backgroundColor: selectedColor == null
      ? null
      : WidgetStatePropertyAll(selectedColor.withValues(alpha: .16)),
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

/// 选中项保留底色、加粗和读屏语义。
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

/// 播放器磨砂右键菜单条目基类。
sealed class PlayerContextMenuEntry<T> {
  const PlayerContextMenuEntry();
}

/// 播放器磨砂右键菜单的操作项。
class PlayerContextMenuItem<T> extends PlayerContextMenuEntry<T> {
  const PlayerContextMenuItem({
    required this.value,
    required this.icon,
    required this.label,
    this.shortcut,
    this.active = false,
  });

  final T value;
  final IconData icon;
  final String label;
  final String? shortcut;

  /// 为真时用播放器选中高光色与实心图标标记当前开启状态。
  final bool active;
}

/// 播放器磨砂右键菜单的细分隔线。
class PlayerContextMenuDivider<T> extends PlayerContextMenuEntry<T> {
  const PlayerContextMenuDivider();
}

/// 弹出与播放浮层同源磨砂玻璃质感的右键菜单。
///
/// 复用 [PlayerOverlaySurface]（超椭圆圆角 + 高斯模糊 + 色彩滤镜 + 1px 玻璃亮边）
/// 与 [PlayerWheelGuardRegion]，保证菜单与画质 / 倍速 / 设置面板视觉完全一致，
/// 同时自动按视口边界四象限翻转定位，避免贴边弹出被裁切。
Future<T?> showPlayerContextMenu<T>({
  required BuildContext context,
  required Offset globalPosition,
  required List<PlayerContextMenuEntry<T>> entries,
}) {
  final enterDuration = motionDuration(context, AppMotion.quick);
  final exitDuration = motionDuration(context, AppMotion.instant);
  return Navigator.of(context, rootNavigator: false).push<T>(
    _PlayerContextMenuRoute<T>(
      anchor: globalPosition,
      entries: entries,
      enterDuration: enterDuration,
      exitDuration: exitDuration,
    ),
  );
}

class _PlayerContextMenuRoute<T> extends PopupRoute<T> {
  _PlayerContextMenuRoute({
    required this.anchor,
    required this.entries,
    required this.enterDuration,
    required this.exitDuration,
  });

  final Offset anchor;
  final List<PlayerContextMenuEntry<T>> entries;
  final Duration enterDuration;
  final Duration exitDuration;

  static const double _screenMargin = 12.0;

  @override
  Color? get barrierColor => Colors.transparent;

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => null;

  @override
  Duration get transitionDuration => enterDuration;

  @override
  Duration get reverseTransitionDuration => exitDuration;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final screenSize = MediaQuery.sizeOf(context);
    final openLeft = anchor.dx > screenSize.width * 0.68;
    final openUp = anchor.dy > screenSize.height * 0.62;
    final scaleAlignment = Alignment(openLeft ? 1 : -1, openUp ? 1 : -1);
    final maxMenuHeight = (screenSize.height - _screenMargin * 2).clamp(
      120.0,
      double.infinity,
    );

    final fade = animation.drive(CurveTween(curve: AppMotion.settle));
    final scale = animation.drive(
      Tween<double>(
        begin: 0.96,
        end: 1.0,
      ).chain(CurveTween(curve: AppMotion.settle)),
    );

    final panel = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: .36),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: PlayerOverlaySurface(
        key: const Key('player_context_menu_surface'),
        dense: true,
        radius: AppRadius.lg,
        padding: const EdgeInsets.all(_panelInset),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: 196,
            maxWidth: 260,
            maxHeight: maxMenuHeight,
          ),
          child: SingleChildScrollView(
            primary: false,
            child: IntrinsicWidth(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final entry in entries)
                    switch (entry) {
                      PlayerContextMenuDivider<T>() => Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        child: Divider(
                          height: 1,
                          thickness: 0.5,
                          color: Colors.white.withValues(alpha: .14),
                        ),
                      ),
                      PlayerContextMenuItem<T>() => _PlayerContextMenuTile<T>(
                        item: entry,
                        onSelected: () => Navigator.of(context).pop(entry.value),
                      ),
                    },
                ],
              ),
            ),
          ),
        ),
      ),
    );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
      },
      child: Focus(
        autofocus: true,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 空白区右键同样立刻关闭，不吞掉用户的二次取消意图。
            GestureDetector(
              behavior: HitTestBehavior.translucent,
              onSecondaryTapDown: (_) => Navigator.of(context).pop(),
            ),
            CustomSingleChildLayout(
              delegate: _PlayerContextMenuLayoutDelegate(
                anchor: anchor,
                margin: _screenMargin,
              ),
              child: FadeTransition(
                opacity: fade,
                child: ScaleTransition(
                  scale: scale,
                  alignment: scaleAlignment,
                  child: PlayerWheelGuardRegion(
                    blocksWheel: true,
                    child: Listener(
                      onPointerSignal: _swallowScroll,
                      child: Material(
                        type: MaterialType.transparency,
                        child: panel,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlayerContextMenuLayoutDelegate extends SingleChildLayoutDelegate {
  const _PlayerContextMenuLayoutDelegate({
    required this.anchor,
    required this.margin,
  });

  final Offset anchor;
  final double margin;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.loose(
        Size(
          (constraints.maxWidth - margin * 2).clamp(0.0, double.infinity),
          (constraints.maxHeight - margin * 2).clamp(0.0, double.infinity),
        ),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    var dx = anchor.dx;
    if (dx + childSize.width > size.width - margin) {
      dx = anchor.dx - childSize.width;
    }
    var dy = anchor.dy;
    if (dy + childSize.height > size.height - margin) {
      dy = anchor.dy - childSize.height;
    }
    final maxX = (size.width - childSize.width - margin).clamp(
      margin,
      double.infinity,
    );
    final maxY = (size.height - childSize.height - margin).clamp(
      margin,
      double.infinity,
    );
    return Offset(dx.clamp(margin, maxX), dy.clamp(margin, maxY));
  }

  @override
  bool shouldRelayout(_PlayerContextMenuLayoutDelegate oldDelegate) =>
      oldDelegate.anchor != anchor || oldDelegate.margin != margin;
}

class _PlayerContextMenuTile<T> extends StatefulWidget {
  const _PlayerContextMenuTile({
    required this.item,
    required this.onSelected,
  });

  final PlayerContextMenuItem<T> item;
  final VoidCallback onSelected;

  @override
  State<_PlayerContextMenuTile<T>> createState() =>
      _PlayerContextMenuTileState<T>();
}

class _PlayerContextMenuTileState<T> extends State<_PlayerContextMenuTile<T>> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final activeColor = item.active ? playerSelectionColorOf(context) : null;
    final iconColor = activeColor ?? Colors.white.withValues(alpha: .82);
    final textColor = activeColor ?? Colors.white;
    final shortcutColor = Colors.white.withValues(alpha: .54);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: PressScale(
        scale: 0.98,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          overlayColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.pressed)
                ? Colors.white.withValues(alpha: .14)
                : Colors.transparent,
          ),
          onTap: widget.onSelected,
          child: AnimatedContainer(
            duration: motionDuration(context, AppMotion.instant),
            curve: AppMotion.settle,
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: _hovered
                  ? Colors.white.withValues(alpha: .09)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: Row(
              children: [
                Icon(
                  item.icon,
                  size: 16,
                  fill: item.active ? 1 : 0,
                  color: iconColor,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: textColor,
                      fontSize: 13,
                      fontWeight: item.active
                          ? FontWeight.w600
                          : FontWeight.w500,
                      shadows: const [
                        Shadow(
                          color: Colors.black54,
                          blurRadius: 3,
                          offset: Offset(0, 1),
                        ),
                      ],
                    ),
                  ),
                ),
                if (item.shortcut != null) ...[
                  const SizedBox(width: 16),
                  Text(
                    item.shortcut!,
                    style: TextStyle(
                      color: shortcutColor,
                      fontSize: 11.5,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
