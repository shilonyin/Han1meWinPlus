import 'dart:async';

import 'package:flutter/material.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';

/// 同一窗口的连续提示只保留最新一条，避免几层文字互相遮挡。
final _activeToast = Expando<OverlayEntry>();

void showAppToast(BuildContext context, String message, {IconData? icon}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null || message.trim().isEmpty) return;
  void dismiss(OverlayEntry entry) {
    if (_activeToast[overlay] != entry) return;
    _activeToast[overlay] = null;
    entry.remove();
    entry.dispose();
  }

  final previous = _activeToast[overlay];
  if (previous != null) dismiss(previous);
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) =>
        _AppToast(message: message, icon: icon, onDone: () => dismiss(entry)),
  );
  _activeToast[overlay] = entry;
  overlay.insert(entry);
}

class _AppToast extends StatefulWidget {
  const _AppToast({required this.message, required this.onDone, this.icon});
  final String message;
  final IconData? icon;
  final VoidCallback onDone;
  @override
  State<_AppToast> createState() => _AppToastState();
}

class _AppToastState extends State<_AppToast>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: AppMotion.brief,
  );
  Timer? _timer;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!motionEnabledOf(context) &&
        _controller.status != AnimationStatus.reverse) {
      _controller.value = 1;
    } else if (_timer == null) {
      _controller.forward();
    }
    _timer ??= Timer(const Duration(milliseconds: 1700), _hide);
  }

  Future<void> _hide() async {
    if (motionEnabledOf(context)) await _controller.reverse();
    if (mounted) widget.onDone();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return IgnorePointer(
      child: SafeArea(
        child: Align(
          alignment: const Alignment(0, .72),
          child: FadeTransition(
            opacity: _controller,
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
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.icon case final icon?) ...[
                        Icon(icon, size: 18, color: scheme.onInverseSurface),
                        const SizedBox(width: 8),
                      ],
                      Flexible(
                        child: Text(
                          widget.message,
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onInverseSurface,
                            decoration: TextDecoration.none,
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
    );
  }
}
