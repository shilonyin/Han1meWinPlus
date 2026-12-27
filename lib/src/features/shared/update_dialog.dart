import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_identity.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../../data/local/update_installer.dart';
import '../../data/remote/update_checker.dart';
import 'press_scale.dart';
import 'release_notes_view.dart';

/// 展示一体化新版本更新弹窗：集发布日期、内陷更新说明、原位下载进度条与自动安装于一体。
///
/// 启动自检与「设置 → 关于 → 检查更新」共用本入口，避免两处弹窗样式和进度反馈割裂。
Future<void> showUpdateAvailableDialog(
  BuildContext context, {
  required UpdateInfo update,
  required bool useMirror,
  Future<void> Function()? beforeExit,
  UpdateInstaller? installer,
}) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: false,
    barrierColor: Colors.black.withValues(alpha: isDark ? .54 : .28),
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    transitionDuration: motionDuration(context, AppMotion.emphasis),
    pageBuilder: (dialogContext, _, __) => DefaultTextStyle.merge(
      style: const TextStyle(decoration: TextDecoration.none),
      child: UpdateAvailableDialog(
        update: update,
        useMirror: useMirror,
        beforeExit: beforeExit,
        installer: installer,
      ),
    ),
    transitionBuilder: (dialogContext, animation, _, child) {
      final isReversing = animation.status == AnimationStatus.reverse;
      final motion = CurveTween(
        curve: isReversing ? AppMotion.crispExit : AppMotion.silk,
      ).animate(animation);
      final opacity = CurveTween(
        curve: isReversing
            ? AppMotion.crispExit
            : const Interval(0.0, 0.75, curve: AppMotion.settle),
      ).animate(animation);
      return FadeTransition(
        opacity: opacity,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.016),
            end: Offset.zero,
          ).animate(motion),
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.975, end: 1).animate(motion),
            child: RepaintBoundary(child: child),
          ),
        ),
      );
    },
  );
}

/// 一体化更新弹窗本体，支持原位切换「待安装 → 正在下载 → 正在校验并安装 → 失败重试」。
class UpdateAvailableDialog extends StatefulWidget {
  const UpdateAvailableDialog({
    super.key,
    required this.update,
    required this.useMirror,
    this.beforeExit,
    this.installer,
  });

  final UpdateInfo update;
  final bool useMirror;
  final Future<void> Function()? beforeExit;
  final UpdateInstaller? installer;

  @override
  State<UpdateAvailableDialog> createState() => _UpdateAvailableDialogState();
}

class _UpdateAvailableDialogState extends State<UpdateAvailableDialog> {
  UpdateInstallStage? _stage;
  double? _progress;
  UpdateDownloadProgress? _bytes;
  Object? _error;
  CancelToken? _cancelToken;
  var _openingReleasePage = false;

  bool get _busy => _stage != null || _openingReleasePage;
  bool get _canCancelDownload => _stage == UpdateInstallStage.downloading;
  bool get _canAutoInstall => UpdateInstaller.canAutoInstall(
    widget.update.downloadUrl,
    expectedSha256: widget.update.sha256,
  );

  @override
  void dispose() {
    _cancelToken?.cancel('dialog_disposed');
    super.dispose();
  }

  String _tr(BuildContext context, String zh, String tw, String en) {
    final locale = Localizations.localeOf(context);
    if (locale.languageCode == 'en') return en;
    final isTw =
        locale.scriptCode == 'Hant' ||
        const {'TW', 'HK', 'MO'}.contains(locale.countryCode);
    return isTw ? tw : zh;
  }

  String _displayVersion(String raw) {
    final trimmed = raw.trim();
    if (trimmed.startsWith('v') || trimmed.startsWith('V')) {
      return trimmed.substring(1);
    }
    return trimmed;
  }

  String? _formattedDate(String raw) {
    final parsed = DateTime.tryParse(raw.trim());
    if (parsed == null) return null;
    final local = parsed.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    return '${local.year}/$month/$day';
  }

  String _formatMb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

  String _stageStatusText(BuildContext context) {
    switch (_stage) {
      case UpdateInstallStage.downloading:
        final snapshot = _bytes;
        if (snapshot != null && snapshot.totalBytes > 0) {
          final pct = ((snapshot.fraction ?? 0) * 100).round();
          final got = _formatMb(snapshot.receivedBytes);
          final total = _formatMb(snapshot.totalBytes);
          return _tr(
            context,
            '正在下载更新 $pct% ($got / $total MB)...',
            '正在下載更新 $pct% ($got / $total MB)...',
            'Downloading update $pct% ($got / $total MB)...',
          );
        }
        return _tr(
          context,
          '正在连接更新源并下载...',
          '正在連接更新源並下載...',
          'Connecting and downloading update...',
        );
      case UpdateInstallStage.verifying:
        return _tr(
          context,
          '正在校验更新完整性...',
          '正在校驗更新完整性...',
          'Verifying update package...',
        );
      case UpdateInstallStage.installing:
        return _tr(
          context,
          '正在校验并安装...',
          '正在校驗並安裝...',
          'Verifying and installing...',
        );
      case null:
        return '';
    }
  }

  Future<void> _startInstall() async {
    if (_busy) return;
    final token = CancelToken();
    setState(() {
      _cancelToken = token;
      _error = null;
      _progress = null;
      _bytes = null;
      _openingReleasePage = !_canAutoInstall;
      _stage = _canAutoInstall
          ? UpdateInstallStage.downloading
          : null;
    });
    final ownedDio = widget.installer == null ? Dio() : null;
    final installer = widget.installer ?? UpdateInstaller(ownedDio!);
    try {
      final completed = await installer.downloadAndInstall(
        widget.update.downloadUrl,
        (value) {
          if (mounted) setState(() => _progress = value);
        },
        useMirror: widget.useMirror,
        expectedSha256: widget.update.sha256,
        fallbackUrl: widget.update.htmlUrl,
        onStage: (stage) {
          if (!mounted) return;
          setState(() {
            _stage = stage;
            if (stage != UpdateInstallStage.downloading) {
              _progress = null;
            }
          });
        },
        onDownloadProgress: (snapshot) {
          if (mounted) setState(() => _bytes = snapshot);
        },
        cancelToken: token,
        beforeExit: widget.beforeExit,
      );
      if (!mounted) return;
      if (!completed) {
        setState(() {
          _stage = null;
          _progress = null;
          _bytes = null;
          _cancelToken = null;
          _openingReleasePage = false;
        });
        return;
      }
      if (!_canAutoInstall || widget.installer != null) {
        Navigator.of(context).pop();
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _stage = null;
        _progress = null;
        _bytes = null;
        _cancelToken = null;
        _openingReleasePage = false;
        _error = error;
      });
    } finally {
      ownedDio?.close(force: false);
    }
  }

  void _handleSecondaryAction() {
    if (_canCancelDownload) {
      _cancelToken?.cancel('user_cancelled');
      return;
    }
    if (_busy) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = AppDesignTokens.accentOf(context);
    final onAccent = AppDesignTokens.onAccentOf(context);
    final ink = AppDesignTokens.inkOf(context);
    final inkSubtle = AppDesignTokens.inkSubtleOf(context);
    final size = MediaQuery.sizeOf(context);

    final version = _displayVersion(widget.update.tagName);
    final title = _tr(
      context,
      '$appName $version 已发布',
      '$appName $version 已發布',
      '$appName $version is available',
    );
    final publishedDate = _formattedDate(widget.update.createdAt);
    final notesLabel = _tr(context, '更新说明', '更新說明', 'Release notes');
    final bodyText = widget.update.body.trim().isEmpty ? l10n.newVersionReleased : widget.update.body;
    final hintText = _canAutoInstall
        ? _tr(
            context,
            '“安装”会下载并校验更新，随后 $appName 在安装期间关闭，完成后自动重新打开。',
            '「安裝」會下載並校驗更新，隨後 $appName 在安裝期間關閉，完成後自動重新打開。',
            '"Install" downloads and verifies the update, then closes $appName to install and automatically reopens it.',
          )
        : _tr(
            context,
            '无法自动校验此更新，请打开发布页手动下载。',
            '無法自動校驗此更新，請開啟發布頁手動下載。',
            'The installer cannot be verified automatically. Open the release page to download it manually.',
          );
    final primaryLabel = switch (_stage) {
      UpdateInstallStage.downloading => _tr(
        context,
        '正在下载...',
        '正在下載...',
        'Downloading...',
      ),
      UpdateInstallStage.verifying || UpdateInstallStage.installing => _tr(
        context,
        '正在安装...',
        '正在安裝...',
        'Installing...',
      ),
      null when _openingReleasePage => _tr(context, '正在打开...', '正在開啟...', 'Opening...'),
      null when !_canAutoInstall => _error == null
          ? _tr(context, '打开发布页', '開啟發布頁', 'Open release page')
          : _tr(context, '重试打开', '重試開啟', 'Retry opening'),
      null => _error == null
          ? _tr(context, '安装', '安裝', 'Install')
          : _tr(context, '重试安装', '重試安裝', 'Retry'),
    };
    final secondaryLabel = _canCancelDownload
        ? l10n.cancel
        : l10n.later;
    final secondaryEnabled = !_busy || _canCancelDownload;
    final canInstall = !_busy;
    final primaryDisabledBg = _busy
        ? accent.withValues(alpha: .42)
        : AppDesignTokens.fieldFillOf(context);
    final primaryDisabledFg = _busy
        ? onAccent.withValues(alpha: .88)
        : AppDesignTokens.inkMutedOf(context);
    final notesFill = isDark
        ? AppDesignTokens.pageBackgroundOf(context)
        : AppDesignTokens.fieldFillOf(context);

    return PopScope(
      canPop: !_busy,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: (size.width - 48).clamp(280.0, 500.0),
            ),
            child: Material(
              color: AppDesignTokens.surfaceOf(context),
              elevation: 16,
              shadowColor: Colors.black.withValues(alpha: isDark ? .56 : .18),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadius.xl),
                side: BorderSide(color: AppDesignTokens.strokeOf(context)),
              ),
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              height: 1.25,
                              color: ink,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        PressScale(
                          enabled: !_busy,
                          child: IconButton(
                            key: const Key('update_dialog_close_button'),
                            onPressed: _busy
                                ? null
                                : () => Navigator.of(context).pop(),
                            tooltip: l10n.close,
                            icon: Icon(
                              Symbols.close_rounded,
                              size: 20,
                              color: _busy
                                  ? inkSubtle.withValues(alpha: .36)
                                  : inkSubtle,
                            ),
                            visualDensity: VisualDensity.compact,
                            style: IconButton.styleFrom(
                              overlayColor: Colors.transparent,
                              minimumSize: const Size(32, 32),
                              padding: EdgeInsets.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (publishedDate != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        _tr(
                          context,
                          '发布于 $publishedDate',
                          '發布於 $publishedDate',
                          'Published $publishedDate',
                        ),
                        style: TextStyle(fontSize: 13, color: inkSubtle),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Text(
                      notesLabel,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: ink,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      key: const Key('update_dialog_notes_box'),
                      decoration: BoxDecoration(
                        color: notesFill,
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        border: Border.all(
                          color: AppDesignTokens.dividerOf(context),
                        ),
                      ),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: (size.height * 0.34).clamp(140.0, 280.0),
                        ),
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(16),
                          child: ReleaseNotesView(body: bodyText),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 40),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: AnimatedSwitcher(
                          duration: motionDuration(context, AppMotion.brief),
                          switchInCurve: AppMotion.settle,
                          switchOutCurve: AppMotion.crispExit,
                          layoutBuilder: (currentChild, previousChildren) =>
                              Stack(
                                alignment: Alignment.centerLeft,
                                children: [
                                  ...previousChildren,
                                  if (currentChild != null) currentChild,
                                ],
                              ),
                          child: _stage != null
                              ? Column(
                                  key: const ValueKey('update_progress_area'),
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(
                                        AppRadius.pill,
                                      ),
                                      child: LinearProgressIndicator(
                                        key: const Key(
                                          'update_dialog_progress_bar',
                                        ),
                                        value:
                                            _stage ==
                                                UpdateInstallStage.downloading
                                            ? _progress
                                            : null,
                                        minHeight: 6,
                                        backgroundColor:
                                            AppDesignTokens.fieldFillOf(
                                              context,
                                            ),
                                        valueColor:
                                            AlwaysStoppedAnimation<Color>(
                                              accent,
                                            ),
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      _stageStatusText(context),
                                      key: const Key(
                                        'update_dialog_status_text',
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: inkSubtle,
                                      ),
                                    ),
                                  ],
                                )
                              : _error != null
                              ? Container(
                                  key: const ValueKey('update_error_area'),
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: scheme.error.withValues(alpha: .10),
                                    borderRadius: BorderRadius.circular(
                                      AppRadius.sm,
                                    ),
                                    border: Border.all(
                                      color: scheme.error.withValues(
                                        alpha: .28,
                                      ),
                                    ),
                                  ),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Icon(
                                        Symbols.error_rounded,
                                        size: 16,
                                        color: scheme.error,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          l10n.updateFailed(_error.toString()),
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            height: 1.45,
                                            color: scheme.error,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              : Text(
                                  hintText,
                                  key: const ValueKey('update_hint_area'),
                                  style: TextStyle(
                                    fontSize: 13,
                                    height: 1.5,
                                    color: inkSubtle,
                                  ),
                                ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        PressScale(
                          enabled: secondaryEnabled,
                          child: TextButton(
                            key: const Key('update_dialog_later_button'),
                            onPressed: secondaryEnabled
                                ? _handleSecondaryAction
                                : null,
                            style: TextButton.styleFrom(
                              foregroundColor: inkSubtle,
                              disabledForegroundColor: inkSubtle.withValues(
                                alpha: .38,
                              ),
                              minimumSize: const Size(0, 40),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  AppRadius.sm,
                                ),
                              ),
                            ),
                            child: Text(
                              secondaryLabel,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        PressScale(
                          enabled: canInstall,
                          child: FilledButton(
                            key: const Key('update_dialog_install_button'),
                            onPressed: canInstall ? _startInstall : null,
                            style: FilledButton.styleFrom(
                              backgroundColor: accent,
                              foregroundColor: onAccent,
                              disabledBackgroundColor: primaryDisabledBg,
                              disabledForegroundColor: primaryDisabledFg,
                              elevation: 0,
                              minimumSize: const Size(0, 40),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  AppRadius.sm,
                                ),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (_busy)
                                  SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: onAccent.withValues(alpha: .85),
                                    ),
                                  )
                                else
                                  Icon(
                                    _canAutoInstall ? Symbols.download_rounded : Symbols.open_in_new_rounded,
                                    size: 18,
                                  ),
                                const SizedBox(width: 8),
                                Text(
                                  primaryLabel,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
