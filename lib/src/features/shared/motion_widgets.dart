import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';

/// 丝滑流体数字过渡。
///
/// 始终保持单个原生 [Text] 节点与等宽数字（`tabularFigures`），绝不切换字体光栅化路径，
/// 彻底消除动画结束帧 1px 跳字；仅在低频数值变化时以极轻的 6px 垂直流体上浮淡入，
/// 连续高频变动时即时清晰刷新，不闪不糊。
class RollingNumber extends StatefulWidget {
  const RollingNumber({
    super.key,
    required this.text,
    this.style,
    this.duration = AppMotion.standard,
    this.textAlign,
    this.maxLines = 1,
    this.overflow = TextOverflow.ellipsis,
  });

  /// 要展示的文本，支持纯数字或带前后缀、小数点、百分比、分隔符的任意字符串。
  final String text;
  final TextStyle? style;
  final Duration duration;
  final TextAlign? textAlign;
  final int maxLines;
  final TextOverflow overflow;

  @override
  State<RollingNumber> createState() => _RollingNumberState();
}

class _RollingNumberState extends State<RollingNumber>
    with SingleTickerProviderStateMixin {
  int _direction = 1;
  DateTime? _lastAnimatedAt;
  AnimationController? _controller;
  CurvedAnimation? _fadeCurve;
  Animation<double>? _fade;

  AnimationController _ensureController() {
    if (_controller != null) return _controller!;
    final controller = AnimationController(
      vsync: this,
      duration: widget.duration,
      value: 1,
    );
    final fadeCurve = CurvedAnimation(
      parent: controller,
      curve: AppMotion.settle,
    );
    _fadeCurve = fadeCurve;
    _fade = Tween<double>(begin: 0.35, end: 1.0).animate(fadeCurve);
    _controller = controller;
    return controller;
  }

  @override
  void didUpdateWidget(covariant RollingNumber oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text == widget.text) return;
    if (!motionEnabledOf(context)) {
      _controller?.value = 1;
      return;
    }
    // 高频连续拖动（如滑块快速移动）间隔短于 90ms 时直接清晰刷新，避免文字反复半透明闪动。
    final now = DateTime.now();
    final elapsedMs = _lastAnimatedAt == null
        ? 999
        : now.difference(_lastAnimatedAt!).inMilliseconds;
    _lastAnimatedAt = now;
    if (elapsedMs < 90) {
      _controller?.value = 1;
      return;
    }
    final oldNum = _extractNumericValue(oldWidget.text);
    final newNum = _extractNumericValue(widget.text);
    if (oldNum != null && newNum != null && oldNum != newNum) {
      _direction = newNum > oldNum ? 1 : -1;
    } else {
      _direction = widget.text.compareTo(oldWidget.text) >= 0 ? 1 : -1;
    }
    final controller = _ensureController();
    controller.duration = motionDuration(context, widget.duration);
    controller.forward(from: 0);
  }

  @override
  void dispose() {
    _fadeCurve?.dispose();
    _controller?.dispose();
    super.dispose();
  }

  static double? _extractNumericValue(String raw) {
    final match = RegExp(r'-?\d+(?:\.\d+)?').firstMatch(raw.replaceAll(',', ''));
    if (match == null) return null;
    return double.tryParse(match.group(0)!);
  }

  @override
  Widget build(BuildContext context) {
    final effectiveStyle = DefaultTextStyle.of(context).style
        .merge(widget.style)
        .copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    final textWidget = Text(
      widget.text,
      style: effectiveStyle,
      textAlign: widget.textAlign,
      maxLines: widget.maxLines,
      overflow: widget.overflow,
    );
    final controller = _controller;
    if (controller == null || !motionEnabledOf(context)) {
      return textWidget;
    }
    return ClipRect(
      child: FadeTransition(
        opacity: _fade!,
        child: AnimatedBuilder(
          animation: controller,
          builder: (context, child) {
            final t = AppMotion.glide.transform(controller.value);
            final dy = (1.0 - t) * 5.0 * _direction;
            return Transform.translate(
              offset: Offset(0, dy),
              transformHitTests: false,
              child: child,
            );
          },
          child: textWidget,
        ),
      ),
    );
  }
}

/// 当状态由假变真（如收藏、打卡成功、勾选）时播放一次克制的零过冲轻柔微缩放。
///
/// 减少动画时完全静默直出，绝不阻塞交互或引发额外布局变动。
class PulseOnChange extends StatefulWidget {
  const PulseOnChange({
    super.key,
    required this.active,
    required this.child,
    this.peakScale = 1.09,
    this.pulseOnDeactivate = false,
  });

  final bool active;
  final Widget child;
  final double peakScale;
  final bool pulseOnDeactivate;

  @override
  State<PulseOnChange> createState() => _PulseOnChangeState();
}

class _PulseOnChangeState extends State<PulseOnChange>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  AnimationController _ensureController() => _controller ??= AnimationController(
    vsync: this,
    duration: AppMotion.standard,
  );

  @override
  void didUpdateWidget(covariant PulseOnChange oldWidget) {
    super.didUpdateWidget(oldWidget);
    final shouldPulse =
        (!oldWidget.active && widget.active) ||
        (widget.pulseOnDeactivate && oldWidget.active && !widget.active);
    if (shouldPulse && motionEnabledOf(context)) {
      final controller = _ensureController();
      controller.duration = motionDuration(context, AppMotion.standard);
      controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) return widget.child;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, child) {
        final t = controller.value;
        // 零过冲平滑轻抬再柔和回落，克制高级、绝不回弹发抖。
        final double scale;
        if (t <= 0 || t >= 1) {
          scale = 1.0;
        } else if (t < 0.42) {
          final p = AppMotion.glide.transform(t / 0.42);
          scale = 1.0 + (widget.peakScale - 1.0) * p;
        } else {
          final p = AppMotion.silk.transform((t - 0.42) / 0.58);
          scale = widget.peakScale + (1.0 - widget.peakScale) * p;
        }
        return Transform.scale(
          scale: scale,
          transformHitTests: false,
          child: child,
        );
      },
      child: widget.child,
    );
  }
}

/// 丝滑显现的对勾图标：柔和淡入加极克制微缩放，无廉价转圈与过冲抖动。
class AnimatedCheckmark extends StatelessWidget {
  const AnimatedCheckmark({
    super.key,
    required this.visible,
    required this.icon,
    this.color,
    this.size = 20,
  });

  final bool visible;
  final IconData icon;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final duration = motionDuration(context, AppMotion.brief);
    return SizedBox.square(
      dimension: size,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: duration,
        curve: AppMotion.settle,
        child: AnimatedScale(
          scale: visible ? 1.0 : 0.84,
          duration: duration,
          curve: visible ? AppMotion.glide : AppMotion.crispExit,
          child: Icon(icon, size: size, color: color),
        ),
      ),
    );
  }
}

/// 按钮加载态平滑切换。
///
/// 进入加载态时文案微缩淡出并平滑切为居中转圈，外框尺寸由 [child] 撑住不跳动。
class AnimatedLoadingLabel extends StatelessWidget {
  const AnimatedLoadingLabel({
    super.key,
    required this.loading,
    required this.child,
    this.indicatorColor,
    this.indicatorSize = 16,
  });

  final bool loading;
  final Widget child;
  final Color? indicatorColor;
  final double indicatorSize;

  @override
  Widget build(BuildContext context) {
    final duration = motionDuration(context, AppMotion.brief);
    final color =
        indicatorColor ??
        IconTheme.of(context).color ??
        DefaultTextStyle.of(context).style.color ??
        AppDesignTokens.accentOf(context);
    return Stack(
      alignment: Alignment.center,
      children: [
        AnimatedOpacity(
          opacity: loading ? 0 : 1,
          duration: duration,
          curve: AppMotion.settle,
          child: AnimatedScale(
            scale: loading ? 0.90 : 1,
            duration: duration,
            curve: AppMotion.glide,
            child: child,
          ),
        ),
        IgnorePointer(
          ignoring: !loading,
          child: AnimatedOpacity(
            opacity: loading ? 1 : 0,
            duration: duration,
            curve: AppMotion.settle,
            child: AnimatedScale(
              scale: loading ? 1 : 0.78,
              duration: duration,
              curve: AppMotion.glide,
              child: loading
                  ? SizedBox.square(
                      dimension: indicatorSize,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(color),
                      ),
                    )
                  : SizedBox.square(dimension: indicatorSize),
            ),
          ),
        ),
      ],
    );
  }
}

/// 拖拽排序时的丝滑微抬升装饰器（macOS / Linear 风格，无歪头斜角）。
///
/// 传给 `ReorderableListView.proxyDecorator`：抓起时卡片轻微放大、加深贴地投影并带
/// 极细主题描边，松手回落时零过冲平顺归位。
Widget liftedReorderProxyDecorator(
  Widget child,
  int index,
  Animation<double> animation,
) {
  return AnimatedBuilder(
    animation: animation,
    builder: (context, inner) {
      final enabled = motionEnabledOf(context);
      final t = enabled ? AppMotion.silk.transform(animation.value) : 0.0;
      final isDark = Theme.of(context).brightness == Brightness.dark;
      final accent = AppDesignTokens.accentOf(context);
      final scale = 1.0 + 0.014 * t;
      return Transform.scale(
        scale: scale,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: t > 0.05
                ? Border.all(
                    color: accent.withValues(alpha: 0.32 * t),
                    width: 1.5,
                  )
                : null,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(
                  alpha: (isDark ? 0.34 : 0.12) * t,
                ),
                blurRadius: 14 * t,
                offset: Offset(0, 6 * t),
              ),
            ],
          ),
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(AppRadius.md),
            clipBehavior: Clip.antiAlias,
            child: inner,
          ),
        ),
      );
    },
    child: RepaintBoundary(child: child),
  );
}

/// 带虚线边框与悬停轻抬动效的文件选择/拖放区。
class InteractiveDropzone extends StatefulWidget {
  const InteractiveDropzone({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.highlighted = false,
    this.actionLabel,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final bool highlighted;
  final String? actionLabel;

  @override
  State<InteractiveDropzone> createState() => _InteractiveDropzoneState();
}

class _InteractiveDropzoneState extends State<InteractiveDropzone> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final accent = AppDesignTokens.accentOf(context);
    final active = _hovered || widget.highlighted;
    final dur = motionDuration(context, AppMotion.standard);
    final radius = AppRadius.md;
    return MouseRegion(
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: CustomPaint(
          painter: _DashedRRectPainter(
            color: active
                ? accent.withValues(alpha: 0.78)
                : AppDesignTokens.strokeOf(context),
            radius: radius,
            strokeWidth: active ? 1.5 : 1.2,
          ),
          child: AnimatedContainer(
            duration: dur,
            curve: AppMotion.settle,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            decoration: BoxDecoration(
              color: active
                  ? accent.withValues(alpha: 0.08)
                  : AppDesignTokens.fieldFillOf(context),
              borderRadius: BorderRadius.circular(radius),
            ),
            child: Row(
              children: [
                AnimatedSlide(
                  offset: active && motionEnabledOf(context)
                      ? const Offset(0, -0.05)
                      : Offset.zero,
                  duration: dur,
                  curve: AppMotion.glide,
                  child: AnimatedContainer(
                    duration: dur,
                    curve: AppMotion.settle,
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: active
                          ? accent.withValues(alpha: 0.16)
                          : AppDesignTokens.surfaceRaisedOf(context),
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                    ),
                    child: Icon(
                      widget.icon,
                      size: 20,
                      color: active ? accent : AppDesignTokens.inkSubtleOf(context),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.title,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: active ? accent : AppDesignTokens.inkOf(context),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.subtitle,
                        style: TextStyle(
                          fontSize: 12,
                          color: AppDesignTokens.inkSubtleOf(context),
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.actionLabel case final label?) ...[
                  const SizedBox(width: 12),
                  AnimatedContainer(
                    duration: dur,
                    curve: AppMotion.settle,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: active
                          ? accent
                          : AppDesignTokens.surfaceRaisedOf(context),
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                      border: Border.all(
                        color: active
                            ? accent
                            : AppDesignTokens.strokeOf(context),
                      ),
                    ),
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: active
                            ? AppDesignTokens.onAccentOf(context)
                            : AppDesignTokens.inkOf(context),
                      ),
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

class _DashedRRectPainter extends CustomPainter {
  const _DashedRRectPainter({
    required this.color,
    required this.radius,
    required this.strokeWidth,
  });

  final Color color;
  final double radius;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    );
    final path = Path()..addRRect(rrect);
    const dashLen = 6.0;
    const gapLen = 4.0;
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final next = math.min(distance + dashLen, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance = next + gapLen;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRRectPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.radius != radius ||
      oldDelegate.strokeWidth != strokeWidth;
}

/// 输错/拒绝时的阻尼水平轻抖包裹器。
class ShakeOnTrigger extends StatefulWidget {
  const ShakeOnTrigger({
    super.key,
    required this.trigger,
    required this.child,
    this.amplitude = 6,
  });

  /// 每次自增即播放一次水平阻尼轻抖。
  final int trigger;
  final Widget child;
  final double amplitude;

  @override
  State<ShakeOnTrigger> createState() => _ShakeOnTriggerState();
}

class _ShakeOnTriggerState extends State<ShakeOnTrigger>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  @override
  void didUpdateWidget(covariant ShakeOnTrigger oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.trigger != oldWidget.trigger && motionEnabledOf(context)) {
      _controller ??= AnimationController(
        vsync: this,
        duration: AppMotion.emphasis,
      );
      _controller!.duration = motionDuration(context, AppMotion.emphasis);
      _controller!.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) return widget.child;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, child) {
        final t = controller.value;
        final dx = t <= 0 || t >= 1
            ? 0.0
            : math.sin(t * math.pi * 4) * (1 - t) * widget.amplitude;
        return Transform.translate(offset: Offset(dx, 0), child: child);
      },
      child: widget.child,
    );
  }
}
