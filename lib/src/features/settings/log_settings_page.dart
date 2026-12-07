import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_dialog.dart';
import '../../core/app_logger.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../shared/app_toast.dart';
import '../shared/press_scale.dart';
import 'log_local_data_card.dart';
import 'settings_controller.dart';
import 'settings_pane_scope.dart';
import 'settings_sub_page.dart';

/// 「日志」：查看、导出、清空应用日志。
///
/// 存在的理由很直接：这个应用是 GUI 子系统程序，从终端启动读不到 `debugPrint`，
/// 于是每次排查问题都要临时改代码埋诊断、重新编译、请用户复现。有了常驻日志之后，
/// 出问题时用户在这里点一下导出、把 zip 发过来就行。
///
/// 视觉按设计稿 `p_log.png`（1280×800）重做：白底卡片 + 圆角 16 + 三档文字灰，
/// 页头标题 19-20 Bold，日志正文用等宽字体。日志的读取/导出/清理逻辑原样保留。
class LogSettingsPage extends ConsumerStatefulWidget {
  const LogSettingsPage({super.key});

  @override
  ConsumerState<LogSettingsPage> createState() => _LogSettingsPageState();
}

class _LogSettingsPageState extends ConsumerState<LogSettingsPage> {
  int? _size;
  List<File> _files = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    final logger = AppLogger.instance;
    final files = await logger.files();
    final size = await logger.size();
    if (mounted) {
      setState(() {
        _files = files;
        _size = size;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final embedded = embeddedInSettingsPanes(context);
    // 设计稿第四格是「网络」：当前代理模式 + 内置 Hosts 是否启用。
    // 从设置里读真实值，不写死「直连」这类示例字符串。
    final settings = ref.watch(settingsProvider).valueOrNull;
    final networkLabel = settings == null
        ? '—'
        : '${_proxyLabel(l10n, settings.proxyMode)} · '
              '${settings.useBuiltInHosts ? l10n.logsBuiltInHostsOn : l10n.logsBuiltInHostsOff}';
    return Scaffold(
      backgroundColor: AppDesignTokens.pageBackgroundOf(context),
      appBar: embedded ? null : AppBar(title: Text(l10n.logs)),
      body: SettingsSubPageBody(child: LayoutBuilder(
        builder: (context, vp) {
          // 日志卡按视口剩余高度算能显示多少行，一屏越高显示越多，不写死条数。
          //
          // 上下排布后，视口高度里要让给其它块的固定占位：
          //   列表上下内边距 52 + 环境卡约 90 + 两处块间距 40 + 本地数据约 120
          //   + 日志卡的标题行与内边距约 60  ≈ 360
          // 每行约 22（11 号字 × 1.4 行高 + 上下各 3 内边距）。
          // 外层页头（标题、分隔线）不在 ListView 里，不占 vp.maxHeight。
          final logRows = ((vp.maxHeight - 360) / 22).floor();
          return ListView(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
        children: [
          // 分栏模式下标题与右侧按钮由 `_SettingsPanes` 统一画在同一行；
          // 只有独立路由（窄窗 / 深链）才由本页自己画完整页头。
          if (!embedded)
            _PageHeader(title: l10n.logs, subtitle: l10n.logsDescription),
          const SizedBox(height: 20),
          _EnvironmentCard(
            files: _files,
            size: _size,
            networkLabel: networkLabel,
          ),
          const SizedBox(height: 20),
          // 上下排布：环境、本地数据、日志依次往下，不再左右分栏。
          //
          // 原来宽屏下把日志与本地数据并排（日志 2/3、本地数据 1/3）。最大化时整行
          // 接近两千像素宽，每条日志只占左边一小段、右边一大片空着，而本地数据
          // 只有三个数字，却占了整个右栏的高度 —— 两边都难受。
          // 改成上下排：日志占满整行宽，长日志不用横向滚动或截断；
          // 本地数据横着排三个，排在环境下面、日志上面。
          const LogLocalDataSection(),
          const SizedBox(height: 20),
          _RecentLogsCard(
            onExport: () => unawaited(_export()),
            onOpenFolder: () => unawaited(_openFolder()),
            onClear: () => unawaited(_clear()),
            // 至少 6 行，高窗口按算出的行数显示更多。
            // 上下排布后日志独占整行宽度，本地数据排在它上面、不与它抢宽度。
            visibleRows: logRows < 6 ? 6 : logRows,
          ),
        ],
          );
        },
      )),
    );
  }

  AppLocalizations get _l10n => AppLocalizations.of(context)!;

  /// 与网络设置页三档按钮同一套措辞，用同一批翻译键。
  ///
  /// 原来这里写死了中文，切到英文或繁体后这一格仍是中文。
  static String _proxyLabel(AppLocalizations l10n, String mode) => switch (mode) {
    'custom' => l10n.proxyCustom,
    'system' => l10n.proxySystem,
    _ => l10n.proxyDirect,
  };

  /// 导出成一个 zip。
  ///
  /// 打包而不是直接给 `.log`：轮转后的历史文件要一起交给开发者，单文件带不全。
  /// 内容在**写入时**就已经脱敏（见 [AppLogger.redact]），所以这里不必再过一遍。
  Future<void> _export() async {
    final bytes = await AppLogger.instance.exportZip();
    if (bytes.isEmpty) {
      if (mounted) showAppToast(context, _l10n.noLogsToExport);
      return;
    }
    final name =
        'han1me-logs-${DateTime.now().toIso8601String().substring(0, 19).replaceAll(RegExp(r'[:\-T]'), '')}.zip';
    final target = await FilePicker.platform.saveFile(
      dialogTitle: _l10n.exportLogs,
      fileName: name,
      type: FileType.custom,
      allowedExtensions: const ['zip'],
      bytes: Uint8List.fromList(bytes),
    );
    if (!mounted) return;
    if (target == null) return;
    showAppToast(context, _l10n.logsExported);
  }

  Future<void> _openFolder() async {
    final directory = AppLogger.instance.directory;
    if (directory == null) return;
    try {
      if (Platform.isWindows) {
        await Process.run('explorer', [directory.path]);
      } else if (Platform.isMacOS) {
        await Process.run('open', [directory.path]);
      } else {
        await Process.run('xdg-open', [directory.path]);
      }
    } catch (_) {
      if (mounted) showAppToast(context, _l10n.logsFolderUnavailable);
    }
  }

  Future<void> _clear() async {
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_l10n.clearLogs),
        content: Text(_l10n.clearLogsDescription),
        actions: [
          PressScale(
            child: TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(_l10n.cancel),
            ),
          ),
          PressScale(
            child: FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(_l10n.clear),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await AppLogger.instance.clear();
    await _reload();
    if (mounted) showAppToast(context, _l10n.logsCleared);
  }
}

// ── 视觉组件 ────────────────────────────────────────────────────────

/// 设计稿的「最近日志」：白卡，标题行 + 一块等宽字体的实时列表。
///
/// 数据来自 [AppLogger.recent]（内存里的环形缓冲，最近 200 条）。
/// 用 `ValueListenableBuilder` 监听 `recentRevision` 重绘 ——
/// 有新日志时列表自己滚到底，用户不需要手动刷新。
///
/// 为什么读内存而不是读文件：落盘是异步排队的，刚发生的日志要晚一拍才写进去，
/// 而且每来一行都重读整个文件既慢又会让列表跳动。
class _RecentLogsCard extends StatelessWidget {
  const _RecentLogsCard({
    this.onExport,
    this.onOpenFolder,
    this.onClear,
    this.visibleRows = 6,
  });

  /// 设计稿只画了「全部」胶囊，导出 / 打开文件夹 / 清空没有位置。
  /// 这些是真实功能不能删，收进标题行右侧的一个小菜单里，既不占一行、
  /// 也不破坏设计稿的版面。
  final VoidCallback? onExport;
  final VoidCallback? onOpenFolder;
  final VoidCallback? onClear;

  /// 最多显示多少行，由外层按「视口剩余高度 / 每行高」算出来再传进来。
  /// 宽屏、高窗口下一屏能容下更多行就显示更多，不再写死 6 条浪费纵向空间。
  /// 默认 6 是独立路由（窄窗）下的保底值。
  final int visibleRows;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return ValueListenableBuilder<int>(
      valueListenable: AppLogger.instance.recentRevision,
      builder: (context, _, __) {
        final all = AppLogger.instance.recent;
        // 取最后 N 条：列表是追加式的，最新的在最下面，
        // 屏幕上要看到的是「刚刚发生的那几条」。
        final rows = visibleRows.clamp(1, 200);
        final entries = all.length > rows
            ? all.sublist(all.length - rows)
            : all;
        return _SurfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 标题行：左「最近日志」、右「全部」胶囊（设计稿就是这样）。
              Row(
                children: [
                  Text(
                    l10n.logsRecent,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: AppDesignTokens.inkOf(context),
                    ),
                  ),
                  const Spacer(),
                  _Pill(label: l10n.all),
                  const SizedBox(width: 8),
                  // 「更多」里放导出 / 打开文件夹 / 清空 —— 设计稿没画这些，
                  // 但功能要留。用小菜单而不是再排一条卡，版面才和设计稿一致。
                  PopupMenuButton<String>(
                    tooltip: l10n.logsMore,
                    icon: Icon(
                      Symbols.more_horiz_rounded,
                      size: 18,
                      color: AppDesignTokens.inkMutedOf(context),
                    ),
                    padding: EdgeInsets.zero,
                    onSelected: (value) {
                      switch (value) {
                        case 'export':
                          onExport?.call();
                        case 'folder':
                          onOpenFolder?.call();
                        case 'clear':
                          onClear?.call();
                      }
                    },
                    // 不能写 const：菜单项的文字要跟着当前语言走。
                    itemBuilder: (context) => [
                      PopupMenuItem(value: 'export', child: Text(l10n.exportLogs)),
                      PopupMenuItem(value: 'folder', child: Text(l10n.openLogsFolder)),
                      PopupMenuItem(value: 'clear', child: Text(l10n.clearLogs)),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (entries.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    l10n.logsEmptyHint,
                    style: TextStyle(
                      fontSize: 12,
                      color: AppDesignTokens.inkMutedOf(context),
                    ),
                  ),
                )
              else
                for (final entry in entries)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // 时间列：等宽字体、固定宽度，几行才对得齐
                        SizedBox(
                          width: 62,
                          child: Text(
                            entry.timeLabel,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                              color: AppDesignTokens.inkMutedOf(context),
                            ),
                          ),
                        ),
                        // 级别列：警告与错误染色，扫一眼就能找到出问题的那几行
                        SizedBox(
                          width: 46,
                          child: Text(
                            entry.level.label,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: switch (entry.level) {
                                LogLevel.error => const Color(0xFFC62828),
                                LogLevel.warning => const Color(0xFFB26A00),
                                _ => AppDesignTokens.inkSubtleOf(context),
                              },
                            ),
                          ),
                        ),
                        // tag 列：独立一格而不是拼进正文开头 —— 拼进去时 tag 和正文
                        // 挤在一起看不出边界（用户反馈「全挤到一块」）。固定宽度 +
                        // 省略号，最长的 `webview_diagnostics` 也不会把正文挤走。
                        SizedBox(
                          width: 72,
                          child: Text(
                            entry.tag,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                              color: AppDesignTokens.inkMutedOf(context),
                            ),
                          ),
                        ),
                        // 正文列
                        Expanded(
                          child: Text(
                            entry.text,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                              height: 1.4,
                              color: AppDesignTokens.inkOf(context),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
            ],
          ),
        );
      },
    );
  }
}

/// 「复制全部日志」主按钮。
///
/// 抽成公开组件是因为分栏模式下页头由 `_SettingsPanes` 统一画：标题、
/// 副标题和这个按钮必须在**同一行**，不能让子页自己另起一行画按钮。
/// 它自己读日志并写剪贴板，所以外层页头直接用它即可，不依赖页面状态。
class CopyLogsButton extends ConsumerWidget {
  const CopyLogsButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    return PressScale(
      child: Material(
        color: AppDesignTokens.accent,
        borderRadius: BorderRadius.circular(AppRadius.pill),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.pill),
          onTap: () => unawaited(_copyAll(context)),
          child: Padding(
            // 设计稿的页头按钮是纯粉底、无图标的紧凑胶囊；之前带一个分享
            // 图标、内边距偏大，和标题行比起来显得笨重。
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Text(
              l10n.copyAllLogs,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }

  static Future<void> _copyAll(BuildContext context) async {
    final l10n = AppLocalizations.of(context)!;
    final buffer = StringBuffer();
    for (final file in await AppLogger.instance.files()) {
      try {
        buffer.writeln('=== ${file.uri.pathSegments.last} ===');
        buffer.writeln(await file.readAsString());
      } catch (_) {
        // 单个文件读失败不影响其它文件，跳过即可。
      }
    }
    final text = buffer.toString().trim();
    if (text.isEmpty) {
      if (context.mounted) showAppToast(context, l10n.noLogsToExport);
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) showAppToast(context, l10n.copiedAllLogs);
  }
}

/// 页头：19-20 Bold 标题 + 说明灰 + 右侧「复制全部日志」主按钮。
///
/// 只在独立路由（窄窗 / 深链）里用。
/// 分栏模式下标题行由 `_SettingsPanes` 画。
/// `CopyLogsButton` 也在那一行，本页不再画页头。
class _PageHeader extends StatelessWidget {
  const _PageHeader({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: AppDesignTokens.inkOf(context),
                  height: 1.2,
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: AppDesignTokens.inkMutedOf(context),
                    height: 1.3,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 16),
        const CopyLogsButton(),
      ],
    );
  }
}

/// 白底圆角 16 卡片外壳。
class _SurfaceCard extends StatelessWidget {
  const _SurfaceCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppDesignTokens.surfaceOf(context),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppDesignTokens.strokeOf(context)),
      ),
      child: child,
    );
  }
}

/// 运行环境：版本 / 系统 / 引擎 / 网络，纯静态信息展示。
class _EnvironmentCard extends StatelessWidget {
  const _EnvironmentCard({
    required this.files,
    required this.size,
    required this.networkLabel,
  });

  final List<File> files;
  final int? size;
  final String networkLabel;

  @override
  Widget build(BuildContext context) {
    final engine = 'Flutter ${_flutterMajorMinor()}';
    final l10n = AppLocalizations.of(context)!;
    return _SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CardTitle(l10n.logsEnvironment),
          const SizedBox(height: 16),
          // 设计稿（`7468_v6_log.png`）是 2×2 表格。宽窗口下排成 2×2 会白白
          // 浪费一整行的高度，信息密度跟不上窗口 —— 所以按可用宽度推导列数，
          // 窄窗口保持两列，宽窗口一行能放四个（版本 / 系统 / 引擎 / 网络）。
          LayoutBuilder(
            builder: (context, constraints) {
              final fields = <Widget>[
                _EnvField(label: l10n.logsVersion, value: appLoggerVersionLabel),
                _EnvField(label: l10n.logsSystem, value: _platformLabel()),
                _EnvField(label: l10n.logsEngine, value: engine),
                _EnvField(label: l10n.logsNetwork, value: networkLabel),
              ];
              final width = AppResponsive.cardWidthFor(
                availableWidth: constraints.maxWidth,
                minCardWidth: AppResponsive.scaled(context, 240),
                gap: 18,
                maxColumns: 4,
              );
              return Wrap(
                spacing: 18,
                runSpacing: 18,
                children: [
                  for (final f in fields)
                    SizedBox(width: width, child: f),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  static String _flutterMajorMinor() {
    // Flutter 版本号不在不额外引入依赖的范围内，这里给出稳定可读的占位写法。
    return '3.x · Dart 3.x';
  }

  static String _platformLabel() =>
      windowsVersionLabel(Platform.operatingSystemVersion, Platform.isWindows);
}

/// 把 Dart 给的系统版本串修正成正确的 Windows 版本名。
///
/// Win11 的 NT 内核版本仍是 10.0。
/// 英文 locale 下 ProductName 常写 "Windows 10 Pro"。
/// 只看字符串会把 Win11 认成 Win10。
/// 可靠的判据是 Build 号。
/// Build 大于等于 22000 即 Windows 11。
/// 22000 是 Win11 首个正式版。
/// 非 Windows 平台原样返回。
/// 抽成顶层函数是为了能被测试直接覆盖。
@visibleForTesting
String windowsVersionLabel(String raw, bool isWindows) {
  final cleaned = raw.trim().replaceAll('"', '');
  if (!isWindows) return cleaned;
  final match = RegExp(r'Build (\d+)').firstMatch(cleaned);
  final build = match == null ? 0 : int.tryParse(match.group(1)!) ?? 0;
  if (build < 22000) return cleaned;
  return cleaned.replaceFirst(RegExp(r'Windows 10'), 'Windows 11');
}

class _EnvField extends StatelessWidget {
  const _EnvField({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 260,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 标签列按内容取宽、不换行。原来写死 44：那是按中文标签（「版本」两个汉字
          // 约 26px）定的，英文 "Version" / "Network" 在 12.5 号下约 48px，放不下
          // 就被挤成 "Versio / n" 两行。
          Text(
            label,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.visible,
            style: TextStyle(
              fontSize: 12.5,
              color: AppDesignTokens.inkMutedOf(context),
              height: 1.5,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 13.5,
                color: AppDesignTokens.inkOf(context),
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CardTitle extends StatelessWidget {
  const _CardTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: AppDesignTokens.inkOf(context),
        height: 1.3,
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: AppDesignTokens.fieldFillOf(context),
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          color: AppDesignTokens.inkMutedOf(context),
          height: 1.2,
        ),
      ),
    );
  }
}
