import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';

class _ToastEntryHandle {
  _ToastEntryHandle(this.entry, this.key);

  final OverlayEntry entry;
  final GlobalKey<_AppToastState> key;
}

/// 同一窗口的连续提示只保留最新一条，原地丝滑切换文案并重置计时。
final _activeToast = Expando<_ToastEntryHandle>();

void showAppToast(BuildContext context, String message, {IconData? icon}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null || message.trim().isEmpty) return;

  final existing = _activeToast[overlay];
  final existingState = existing?.key.currentState;
  if (existing != null && existingState != null && existingState.mounted) {
    existingState.update(message, icon);
    return;
  }

  void dismiss(_ToastEntryHandle handle) {
    if (_activeToast[overlay] != handle) return;
    _activeToast[overlay] = null;
    handle.entry.remove();
    handle.entry.dispose();
  }

  if (existing != null) dismiss(existing);
  final key = GlobalKey<_AppToastState>();
  late final _ToastEntryHandle handle;
  final entry = OverlayEntry(
    builder: (_) => _AppToast(
      key: key,
      message: message,
      icon: icon,
      onDone: () => dismiss(handle),
    ),
  );
  handle = _ToastEntryHandle(entry, key);
  _activeToast[overlay] = handle;
  overlay.insert(entry);
}

class _AppToast extends StatefulWidget {
  const _AppToast({
    super.key,
    required this.message,
    required this.onDone,
    this.icon,
  });

  final String message;
  final IconData? icon;
  final VoidCallback onDone;

  @override
  State<_AppToast> createState() => _AppToastState();
}

class _AppToastState extends State<_AppToast>
    with SingleTickerProviderStateMixin {
  late String _message = widget.message;
  late IconData? _icon = widget.icon;
  var _revision = 0;
  var _hovered = false;

  late final _controller = AnimationController(
    vsync: this,
    duration: AppMotion.standard,
    reverseDuration: AppMotion.brief,
  );
  late final _motion = CurvedAnimation(
    parent: _controller,
    curve: AppMotion.glide,
    reverseCurve: AppMotion.crispExit,
  );
  late final _fade = CurvedAnimation(
    parent: _controller,
    curve: AppMotion.settle,
    reverseCurve: AppMotion.crispExit,
  );
  late final Animation<Offset> _slide = Tween<Offset>(
    begin: const Offset(0, 0.24),
    end: Offset.zero,
  ).animate(_motion);
  late final Animation<double> _scale = Tween<double>(
    begin: 0.96,
    end: 1.0,
  ).animate(_motion);
  Timer? _timer;

  void update(String message, IconData? icon) {
    if (!mounted) return;
    setState(() {
      _message = message;
      _icon = icon;
      _revision++;
    });
    if (motionEnabledOf(context)) {
      if (_controller.status == AnimationStatus.reverse ||
          _controller.value < 1) {
        _controller.forward();
      }
    } else {
      _controller.value = 1;
    }
    _armTimer();
  }

  void _armTimer() {
    _timer?.cancel();
    if (_hovered) return;
    _timer = Timer(AppMotion.toastHold, _hide);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!motionEnabledOf(context)) {
      _controller.value = 1;
    } else if (_timer == null) {
      _controller.forward();
    }
    _timer ??= Timer(AppMotion.toastHold, _hide);
  }

  Future<void> _hide() async {
    if (!mounted) return;
    final hideRevision = _revision;
    if (motionEnabledOf(context)) {
      await _controller.reverse();
    }
    // 退场动画期间若被新的 showAppToast 复用（_revision 变化或控制器已重新 forward），
    // 不能销毁新提示。
    if (!mounted || hideRevision != _revision) return;
    if (motionEnabledOf(context) &&
        _controller.status != AnimationStatus.dismissed) {
      return;
    }
    widget.onDone();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _motion.dispose();
    _fade.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final contentRow = Row(
      key: ValueKey<int>(_revision),
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_icon case final icon?) ...[
          Icon(
            icon,
            size: 18,
            color: AppDesignTokens.accentOf(context),
          ),
          const SizedBox(width: 8),
        ],
        Flexible(
          child: Text(
            _message,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onInverseSurface,
              fontWeight: FontWeight.w500,
              decoration: TextDecoration.none,
            ),
          ),
        ),
      ],
    );

    // 全部改用合成器直通的 Transition + RepaintBoundary，避免 Opacity 每帧触发 4K saveLayer 掉帧。
    return SafeArea(
      child: Align(
        alignment: const Alignment(0, .74),
        child: FadeTransition(
          opacity: _fade,
          child: SlideTransition(
            position: _slide,
            child: ScaleTransition(
              scale: _scale,
              child: RepaintBoundary(
                child: MouseRegion(
                  onEnter: (_) {
                    _hovered = true;
                    _timer?.cancel();
                  },
                  onExit: (_) {
                    _hovered = false;
                    _armTimer();
                  },
                  child: GestureDetector(
                    onTap: _hide,
                    child: Semantics(
                      liveRegion: true,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 460),
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 24),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.inverseSurface,
                            borderRadius: BorderRadius.circular(AppRadius.md),
                            border: Border.all(
                              color: scheme.onInverseSurface.withValues(
                                alpha: isDark ? .12 : .08,
                              ),
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(
                                  alpha: isDark ? .34 : .14,
                                ),
                                blurRadius: 12,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: AnimatedSwitcher(
                            duration: motionDuration(context, AppMotion.quick),
                            switchInCurve: AppMotion.settle,
                            switchOutCurve: AppMotion.crispExit,
                            child: contentRow,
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
    );
  }
}
