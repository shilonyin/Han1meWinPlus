import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../../core/spring_motion.dart';
import '../shared/hero_theme.dart';
import '../shared/ink_action.dart';
import '../shared/motion_widgets.dart';
import '../shared/press_scale.dart';

/// 丝滑单层自绘开关：临界阻尼平滑滑移 + 按压微拉伸，零嵌套隐式动画、160Hz 满帧无撕裂。
class SettingsSwitch extends StatefulWidget {
  const SettingsSwitch({
    required this.value,
    required this.onChanged,
    super.key,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  State<SettingsSwitch> createState() => _SettingsSwitchState();
}

class _SettingsSwitchState extends State<SettingsSwitch>
    with TickerProviderStateMixin {
  static const double _trackWidth = 44;
  static const double _trackHeight = 24;

  late final AnimationController _position = AnimationController.unbounded(
    vsync: this,
    value: widget.value ? 1.0 : 0.0,
  );
  late final AnimationController _press = AnimationController(
    vsync: this,
    duration: AppMotion.quick,
  );
  late final Listenable _repaint = Listenable.merge([_position, _press]);
  bool _hovered = false;
  bool _focused = false;

  bool get _enabled => widget.onChanged != null;

  @override
  void didUpdateWidget(covariant SettingsSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      final target = widget.value ? 1.0 : 0.0;
      if (!motionEnabledOf(context)) {
        _position.value = target;
      } else {
        springTo(_position, target, AppSpring.switchThumb, arrived: false);
      }
    }
  }

  @override
  void dispose() {
    _position.dispose();
    _press.dispose();
    super.dispose();
  }

  void _setPressed(bool down) {
    if (!motionEnabledOf(context)) {
      _press.value = 0;
      return;
    }
    if (down) {
      _press.animateTo(1, duration: AppMotion.quick, curve: AppMotion.glide);
    } else {
      _press.animateTo(0, duration: AppMotion.brief, curve: AppMotion.silk);
    }
  }

  void _toggle() {
    if (!_enabled) return;
    widget.onChanged!(!widget.value);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = _enabled;
    final activeTrack = enabled
        ? scheme.primary
        : scheme.onSurface.withValues(alpha: .16);
    final inactiveTrack = enabled
        ? AppDesignTokens.switchTrackOffOf(context)
        : scheme.onSurface.withValues(alpha: .12);
    final activeThumb = enabled
        ? scheme.onPrimary
        : scheme.onSurface.withValues(alpha: .38);
    final inactiveThumb = enabled
        ? Colors.white
        : scheme.onSurface.withValues(alpha: .38);

    return Semantics(
      toggled: widget.value,
      enabled: enabled,
      child: FocusableActionDetector(
        enabled: enabled,
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        onShowHoverHighlight: (v) => setState(() => _hovered = v),
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              _toggle();
              return null;
            },
          ),
        },
        mouseCursor: enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: enabled ? _toggle : null,
          onTapDown: enabled ? (_) => _setPressed(true) : null,
          onTapUp: enabled ? (_) => _setPressed(false) : null,
          onTapCancel: enabled ? () => _setPressed(false) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
            child: RepaintBoundary(
              child: CustomPaint(
                size: const Size(_trackWidth, _trackHeight),
                painter: _SwitchPainter(
                  repaint: _repaint,
                  position: _position,
                  press: _press,
                  activeTrack: activeTrack,
                  inactiveTrack: inactiveTrack,
                  activeThumb: activeThumb,
                  inactiveThumb: inactiveThumb,
                  focusColor: scheme.primary,
                  hovered: _hovered && enabled,
                  focused: _focused,
                  enabled: enabled,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SwitchPainter extends CustomPainter {
  _SwitchPainter({
    required super.repaint,
    required this.position,
    required this.press,
    required this.activeTrack,
    required this.inactiveTrack,
    required this.activeThumb,
    required this.inactiveThumb,
    required this.focusColor,
    required this.hovered,
    required this.focused,
    required this.enabled,
  });

  final Animation<double> position;
  final Animation<double> press;
  final Color activeTrack;
  final Color inactiveTrack;
  final Color activeThumb;
  final Color inactiveThumb;
  final Color focusColor;
  final bool hovered;
  final bool focused;
  final bool enabled;

  @override
  void paint(Canvas canvas, Size size) {
    final t = position.value.clamp(0.0, 1.0);
    final p = press.value.clamp(0.0, 1.0);
    final trackRadius = size.height / 2;
    final trackRect = Offset.zero & size;
    final trackRRect = RRect.fromRectAndRadius(
      trackRect,
      Radius.circular(trackRadius),
    );

    var trackColor = Color.lerp(inactiveTrack, activeTrack, t)!;
    if (hovered) {
      trackColor = Color.alphaBlend(
        Colors.white.withValues(alpha: .08),
        trackColor,
      );
    }

    if (focused) {
      final focusRect = trackRect.inflate(2);
      canvas.drawRRect(
        RRect.fromRectAndRadius(focusRect, Radius.circular(trackRadius + 2)),
        Paint()
          ..color = focusColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }

    canvas.drawRRect(trackRRect, Paint()..color = trackColor);

    const inset = 3.0;
    final thumbHeight = size.height - inset * 2;
    final thumbWidth = lerpDouble(thumbHeight, thumbHeight + 3.0, p)!;
    final maxTravel = size.width - inset * 2 - thumbWidth;
    final left = inset + maxTravel * t;
    final thumbRect = Rect.fromLTWH(left, inset, thumbWidth, thumbHeight);
    final thumbRRect = RRect.fromRectAndRadius(
      thumbRect,
      Radius.circular(thumbHeight / 2),
    );

    if (enabled) {
      final shadowPaint = Paint()
        ..color = Colors.black.withValues(alpha: hovered ? .22 : .14)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5);
      canvas.drawRRect(thumbRRect.shift(const Offset(0, 1)), shadowPaint);
    }

    final thumbColor = Color.lerp(inactiveThumb, activeThumb, t)!;
    canvas.drawRRect(thumbRRect, Paint()..color = thumbColor);
  }

  @override
  bool shouldRepaint(covariant _SwitchPainter oldDelegate) =>
      oldDelegate.activeTrack != activeTrack ||
      oldDelegate.inactiveTrack != inactiveTrack ||
      oldDelegate.activeThumb != activeThumb ||
      oldDelegate.inactiveThumb != inactiveThumb ||
      oldDelegate.focusColor != focusColor ||
      oldDelegate.hovered != hovered ||
      oldDelegate.focused != focused ||
      oldDelegate.enabled != enabled;
}

/// 保留 Material 的键盘步进和读屏增减操作，零额外重建保证高刷跟手。
class SettingsSlider extends StatelessWidget {
  const SettingsSlider({
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 1,
    this.divisions,
    this.label,
    super.key,
  });

  final double value;
  final ValueChanged<double>? onChanged;
  final double min;
  final double max;
  final int? divisions;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final accent = AppDesignTokens.accentOf(context);
    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 5,
        trackShape: const RoundedRectSliderTrackShape(),
        thumbShape: const RoundSliderThumbShape(
          enabledThumbRadius: 7.5,
          elevation: 1.5,
          pressedElevation: 4,
        ),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
        valueIndicatorShape: const PaddleSliderValueIndicatorShape(),
        valueIndicatorColor: accent,
        valueIndicatorTextStyle: TextStyle(
          color: AppDesignTokens.onAccentOf(context),
          fontSize: 12,
          fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
        tickMarkShape: SliderTickMarkShape.noTickMark,
        activeTrackColor: accent,
        inactiveTrackColor: AppDesignTokens.strokeOf(context),
        thumbColor: accent,
        overlayColor: accent.withValues(alpha: .14),
      ),
      child: Slider(
        value: value.clamp(min, max),
        min: min,
        max: max,
        divisions: divisions,
        label: label,
        onChanged: onChanged,
      ),
    );
  }
}

/// 分段选择器：单块真实浮起胶囊以零过冲丝滑流体轨道滑移，兼容换行与字号缩放。
class SettingsSegments<T> extends StatefulWidget {
  const SettingsSegments({
    required this.options,
    required this.value,
    required this.onChanged,
    super.key,
  });

  final List<(T, String, IconData)> options;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  State<SettingsSegments<T>> createState() => _SettingsSegmentsState<T>();
}

class _SettingsSegmentsState<T> extends State<SettingsSegments<T>> {
  final _containerKey = GlobalKey();
  final _itemKeys = <T, GlobalKey>{};
  Rect? _activeRect;
  bool _measureScheduled = false;

  @override
  void initState() {
    super.initState();
    _scheduleMeasure();
  }

  @override
  void didUpdateWidget(covariant SettingsSegments<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    final valid = {for (final (option, _, _) in widget.options) option};
    _itemKeys.removeWhere((key, _) => !valid.contains(key));
    _scheduleMeasure();
  }

  void _scheduleMeasure() {
    if (_measureScheduled) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      _measureActive();
    });
  }

  void _measureActive() {
    if (!mounted) return;
    final containerBox =
        _containerKey.currentContext?.findRenderObject() as RenderBox?;
    final itemBox =
        _itemKeys[widget.value]?.currentContext?.findRenderObject()
            as RenderBox?;
    if (containerBox == null ||
        itemBox == null ||
        !containerBox.hasSize ||
        !itemBox.hasSize) {
      return;
    }
    final topLeft = itemBox.localToGlobal(Offset.zero, ancestor: containerBox);
    final rect = topLeft & itemBox.size;
    if (_activeRect == null ||
        (_activeRect!.left - rect.left).abs() > 0.5 ||
        (_activeRect!.top - rect.top).abs() > 0.5 ||
        (_activeRect!.width - rect.width).abs() > 0.5 ||
        (_activeRect!.height - rect.height).abs() > 0.5) {
      setState(() => _activeRect = rect);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = heroIsDark(context);
    final radius = BorderRadius.circular(AppRadius.xs);
    final pillFill = Color.alphaBlend(
      scheme.primary.withValues(alpha: isDark ? .14 : 0),
      AppDesignTokens.surfaceRaisedOf(context),
    );
    final pillDecoration = BoxDecoration(
      borderRadius: radius,
      color: pillFill,
      border: Border.all(color: AppDesignTokens.strokeOf(context)),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: isDark ? .20 : .06),
          blurRadius: 4,
          offset: const Offset(0, 1),
        ),
      ],
    );

    return RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: AppDesignTokens.fieldFillOf(context),
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: LayoutBuilder(
            builder: (context, _) {
              _scheduleMeasure();
              return Stack(
                key: _containerKey,
                children: [
                  if (_activeRect case final rect?)
                    AnimatedPositioned(
                      duration: motionDuration(context, AppMotion.emphasis),
                      curve: AppMotion.glide,
                      left: rect.left,
                      top: rect.top,
                      width: rect.width,
                      height: rect.height,
                      child: IgnorePointer(
                        child: DecoratedBox(decoration: pillDecoration),
                      ),
                    ),
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      for (final (option, label, icon) in widget.options)
                        Semantics(
                          button: true,
                          selected: option == widget.value,
                          child: DecoratedBox(
                            key: _itemKeys.putIfAbsent(option, GlobalKey.new),
                            decoration:
                                _activeRect == null && option == widget.value
                                ? pillDecoration
                                : const BoxDecoration(),
                            child: InkAction(
                              color: option == widget.value
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant,
                              onTap: () {
                                if (widget.value != option) {
                                  widget.onChanged(option);
                                }
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(icon, size: 17),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        label,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 单选项保留完整说明，选中和焦点各用独立的视觉提示。
class SettingsChoice extends StatelessWidget {
  const SettingsChoice({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    required this.selected,
    required this.onTap,
    this.compact = false,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final bool selected;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = scheme.primary;
    final radius = BorderRadius.circular(AppRadius.sm);
    return Semantics(
      checked: selected,
      inMutuallyExclusiveGroup: true,
      child: AnimatedContainer(
        duration: motionDuration(context, AppMotion.brief),
        curve: AppMotion.settle,
        decoration: BoxDecoration(
          color: accent.withValues(
            alpha: selected ? (compact ? .09 : .055) : 0,
          ),
          borderRadius: radius,
        ),
        child: PressScale(
          scale: compact ? .99 : .997,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onTap,
              borderRadius: radius,
              hoverColor: selected
                  ? Colors.transparent
                  : scheme.onSurface.withValues(alpha: .035),
              focusColor: accent.withValues(alpha: .16),
              child: Padding(
                padding: compact
                    ? const EdgeInsets.symmetric(horizontal: 12, vertical: 10)
                    : const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: compact ? 24 : 40),
                  child: Row(
                    children: [
                      if (icon != null) ...[
                        Icon(
                          icon,
                          size: 22,
                          color: selected
                              ? accent
                              : AppDesignTokens.inkSubtleOf(context),
                        ),
                        const SizedBox(width: 16),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: TextStyle(
                                color: AppDesignTokens.inkOf(context),
                                fontSize: compact ? 14 : 15,
                                fontWeight: selected
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                              ),
                            ),
                            if (subtitle != null &&
                                subtitle!.isNotEmpty &&
                                subtitle != title) ...[
                              const SizedBox(height: 4),
                              Text(
                                subtitle!,
                                style: TextStyle(
                                  color: AppDesignTokens.inkSubtleOf(context),
                                  fontSize: 13,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      AnimatedCheckmark(
                        visible: selected,
                        icon: Symbols.check_rounded,
                        color: accent,
                        size: 20,
                      ),
                    ],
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
