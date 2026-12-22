import '../../core/app_motion.dart';
import 'dart:async';

import 'package:dlna_dart/dlna.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../l10n/app_localizations.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../domain/models/video.dart';
import '../shared/app_toast.dart';
import '../shared/press_scale.dart';
import 'player_overlay_surface.dart';

class AndroidCastButton extends ConsumerWidget {
  const AndroidCastButton({super.key, required this.sources, required this.quality});

  final List<VideoSource> sources;
  final ValueListenable<String?> quality;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (sources.isEmpty) return const SizedBox.shrink();
    return ValueListenableBuilder<String?>(
      valueListenable: quality,
      builder: (context, selected, _) {
        final source = sources
                .where((s) => s.quality == selected)
                .firstOrNull ??
            sources.first;
        return PressScale(
          child: IconButton(
            style: playerOverlayIconStyle,
            // 与顶栏同一排的关键帧按钮（`Icon(size: 22)`）同一套规格：默认的 24 图标
            // 配 48 点击区，摆在 12 号字的时间戳旁边显得又大又突兀。
            // 点击区收到 32（`IconButton` 最小可点范围），既不抢视线也不难点。
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            tooltip: AppLocalizations.of(context)!.castToDevice,
            onPressed: () => _showDevices(context, source.url),
            icon: const Icon(Symbols.cast_rounded),
          ),
        );
      },
    );
  }

  Future<void> _showDevices(BuildContext context, String url) async {
    final manager = DLNAManager();
    StreamSubscription? subscription;
    Timer? timeout;
    try {
      final session = await manager.start();
      // start() 异步返回时按钮可能已随页面销毁，弹窗不能挂到失效的 context 上。
      if (!context.mounted) return;
      var devices = <dynamic>[];
      var timedOut = false;
      await showGeneralDialog<void>(
        context: context,
        barrierDismissible: true,
        barrierLabel: AppLocalizations.of(context)!.castToDevice,
        barrierColor: Colors.black38,
        transitionDuration: motionDuration(context, AppMotion.brief),
        pageBuilder: (c, a, s) => Center(
          child: StatefulBuilder(
            builder: (ctx, setState) {
              subscription ??= session.devices.stream.listen((items) {
                devices = items.values.toList();
                setState(() {});
              });
              // 设备发现是组播，可能一直没有设备：给个明确结果，别无限转圈。
              timeout ??= Timer(const Duration(seconds: 10), () {
                if (ctx.mounted && devices.isEmpty) {
                  setState(() => timedOut = true);
                }
              });
              return Padding(
                padding: const EdgeInsets.all(24),
                child: SizedBox(
                  width: AppResponsive.scaled(ctx, 360).clamp(0.0, 420.0),
                  child: PlayerOverlaySurface(
                    radius: AppRadius.lg,
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            const Icon(Symbols.cast_rounded,
                                color: Colors.white, size: 20),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                AppLocalizations.of(ctx)!.castToDevice,
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        if (devices.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 20),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (!timedOut)
                                  const SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white70),
                                  ),
                                const SizedBox(height: 12),
                                Text(
                                  timedOut
                                      ? '未发现设备，请确认电视 / 盒子与电脑在同一网络并已开启投屏'
                                      : '正在搜索同一网络下的投屏设备…',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                      color: Colors.white60, fontSize: 12),
                                ),
                              ],
                            ),
                          )
                        else
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 260),
                            child: ListView.builder(
                              shrinkWrap: true,
                              itemCount: devices.length,
                              itemBuilder: (c, i) {
                                final device = devices[i];
                                return ListTile(
                                  leading: const Icon(
                                      Symbols.cast_connected_rounded,
                                      color: Colors.white70),
                                  title: Text(
                                    device.info.friendlyName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        color: Colors.white, fontSize: 13),
                                  ),
                                  subtitle: Text(
                                    device.info.deviceType.split(':').last,
                                    style: const TextStyle(
                                        color: Colors.white54, fontSize: 11),
                                  ),
                                  onTap: () async {
                                    final target = DLNADevice(device.info);
                                    final hostContext = context;
                                    try {
                                      // 严格串行先下发 URI 再发 Play，避免设备收到 Play 时 URI 尚未就绪。
                                      await target.setUrl(url);
                                      await target.play();
                                      if (c.mounted) Navigator.pop(c);
                                      if (hostContext.mounted) {
                                        showAppToast(
                                          hostContext,
                                          '${AppLocalizations.of(hostContext)!.castToDevice}: ${device.info.friendlyName}',
                                        );
                                      }
                                    } catch (error) {
                                      if (c.mounted) Navigator.pop(c);
                                      if (hostContext.mounted) {
                                        showAppToast(
                                          hostContext,
                                          AppLocalizations.of(hostContext)!.loadFailed('$error'),
                                        );
                                      }
                                    }
                                  },
                                );
                              },
                            ),
                          ),
                        const SizedBox(height: 6),
                        Align(
                          alignment: Alignment.centerRight,
                          child: PressScale(child: TextButton(
                            onPressed: () => Navigator.pop(ctx),
                            child: Text(
                              AppLocalizations.of(ctx)!.cancel,
                              style:
                                  const TextStyle(color: Colors.white70),
                            ),
                          )),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        transitionBuilder: (c, a, s, child) =>
            FadeTransition(opacity: a, child: child),
      );
    } finally {
      timeout?.cancel();
      await subscription?.cancel();
      manager.stop();
    }
  }
}
