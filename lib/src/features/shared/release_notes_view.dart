import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../../data/remote/release_notes.dart';
import 'press_scale.dart';

/// 「发现新版本」的正文区：结构化渲染 body，解析不出结构时退回纯文本。
///
/// 启动自检与关于页「检查更新」两处共用同一个 [ReleaseNotesView]，
/// 免得两个弹窗的排版各走各的（原先两处都直接 `Text(body)`，改一处会漏一处）。
///
/// 高度上限按屏高比例算而不是写死像素：文字放大时弹窗要跟着长高，
/// 写死 400 会在 140% 字号下把内容裁掉。
class ReleaseNotesBody extends StatelessWidget {
  const ReleaseNotesBody({
    super.key,
    required this.body,
    this.fallbackText,
    this.maxHeightRatio = .6,
  });

  /// GitHub Release 的 body 原文。
  final String body;

  /// body 为空时显示的替代文案（例如「已发布新版本。」）。
  final String? fallbackText;

  /// 正文区最高占屏高的比例，超出后内部滚动。
  final double maxHeightRatio;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final size = MediaQuery.sizeOf(context);
    final text = body.trim().isEmpty ? (fallbackText ?? l10n.newVersionReleased) : body;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: 560, maxHeight: size.height * maxHeightRatio),
      child: SingleChildScrollView(
        child: ReleaseNotesView(body: text),
      ),
    );
  }
}

/// 发布说明的结构化渲染。
///
/// ## 为什么要自己排而不是直接 `Text(body)`
///
/// GitHub Release 的 body 是 Markdown，原先当纯文本显示时层级全丢：
/// `## 改进` 只是一行和正文同权重的字，SHA256 的 64 位长串把版面撑乱。
/// 结构化排版把标题、条目、表格各自归位，校验信息收进默认折叠的区里。
///
/// ## 降级
///
/// [parseReleaseNotes] 认不出任何结构时 [ReleaseNotes.hasStructure] 为假，
/// 这里直接退回纯文本 —— body 格式由 CI 生成、随时可能变，
/// 认不出时宁可显示粗糙的原文，也不能空白或崩。
class ReleaseNotesView extends StatelessWidget {
  const ReleaseNotesView({super.key, required this.body});

  /// GitHub Release 的 body 原文。
  final String body;

  @override
  Widget build(BuildContext context) {
    final parsed = parseReleaseNotes(body);
    if (parsed == null || parsed.isEmpty) {
      return _PlainFallback(body: body);
    }
    if (!parsed.hasStructure) return _PlainFallback(body: body);
    final split = splitChecksums(parsed.blocks);
    final blocks = expandParagraphLinks(split.rest);
    if (blocks.isEmpty && split.checksums.isEmpty) {
      return _PlainFallback(body: body);
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var index = 0; index < blocks.length; index++) ...[
          if (index > 0) const SizedBox(height: 12),
          _BlockView(block: blocks[index]),
        ],
        if (split.checksums.isNotEmpty) ...[
          if (blocks.isNotEmpty) const SizedBox(height: 16),
          _ChecksumSection(checksums: split.checksums),
        ],
      ],
    );
  }
}

/// 纯文本兜底：解析失败或 body 没有结构时用。
///
/// 仍然限宽限高可滚动 —— 降级只该让层级消失，不该让内容溢出或撑满全屏。
class _PlainFallback extends StatelessWidget {
  const _PlainFallback({required this.body});

  final String body;

  @override
  Widget build(BuildContext context) => SelectableText(
    body.trim(),
    style: TextStyle(fontSize: 13, height: 1.6, color: AppDesignTokens.inkSubtleOf(context)),
  );
}

class _BlockView extends StatelessWidget {
  const _BlockView({required this.block});

  final ReleaseNoteBlock block;

  @override
  Widget build(BuildContext context) => switch (block) {
    ReleaseNoteHeading(:final text, :final level) => _Heading(text: text, level: level),
    ReleaseNoteList(:final items) => _BulletList(items: items),
    ReleaseNoteParagraph(:final text) => _Paragraph(text: text),
    ReleaseNoteTable(:final header, :final rows) => _Table(header: header, rows: rows),
    ReleaseNoteVerbatim(:final text, :final isQuote) => _Verbatim(text: text, isQuote: isQuote),
    ReleaseNoteLink(:final label, :final url) => _LinkRow(label: label, url: url),
    ReleaseNoteChecksum(:final label, :final value) => _ChecksumRow(label: label, value: value),
  };
}

/// 分组标题：`##` 加重 + 次级墨色，`###` 再降一档。
///
/// 标题下不画分隔线。
///
/// 标题本身的字重已经和正文拉开，再加一条线会让每个分组都像一张卡，
/// 短说明（两三条）时整屏都是线。
class _Heading extends StatelessWidget {
  const _Heading({required this.text, required this.level});

  final String text;
  final int level;

  @override
  Widget build(BuildContext context) {
    // `##` 是发布说明里最常见的一级分组，`###` 是它下面的子分组，
    // `####` 及更深只在个别说明里出现，统一按子分组处理。
    final isTop = level <= 2;
    return Padding(
      // 标题与其下内容的间距比块间间距小：标题是「属于下面那段」的，
      // 间距给大了会让人以为是上一段的小尾巴。
      padding: EdgeInsets.only(top: isTop ? 4 : 0, bottom: 4),
      child: Semantics(
        header: true,
        child: Text(
          text,
          style: TextStyle(
            fontSize: isTop ? 14 : 13,
            fontWeight: isTop ? FontWeight.w700 : FontWeight.w600,
            height: 1.35,
            color: isTop ? AppDesignTokens.inkOf(context) : AppDesignTokens.inkSubtleOf(context),
          ),
        ),
      ),
    );
  }
}

/// 带圆点的条目列表。
class _BulletList extends StatelessWidget {
  const _BulletList({required this.items});

  final List<String> items;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var index = 0; index < items.length; index++) ...[
        if (index > 0) const SizedBox(height: 6),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 圆点用一个小 Container 画而不是 `Text('·')`：字符圆点随字号和字体走，
            // 中文字体下会偏上偏小，固定 4px 的圆点在任何缩放下位置都一样。
            Padding(
              padding: const EdgeInsets.only(top: 8, right: 8),
              child: Container(
                width: 4,
                height: 4,
                decoration: BoxDecoration(
                  color: AppDesignTokens.inkMutedOf(context),
                  shape: BoxShape.circle,
                ),
              ),
            ),
            Expanded(
              child: Text(
                items[index],
                style: TextStyle(fontSize: 13, height: 1.6, color: AppDesignTokens.inkSubtleOf(context)),
              ),
            ),
          ],
        ),
      ],
    ],
  );
}

class _Paragraph extends StatelessWidget {
  const _Paragraph({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(fontSize: 13, height: 1.6, color: AppDesignTokens.inkSubtleOf(context)),
  );
}

/// 表格：首列左对齐、其余右对齐。
///
/// 文件名那列要占掉大部分宽度（`Han1meWinPlus-windows-x64.zip` 很长的），
/// 数值列按内容取宽右对齐即可 —— 用 `Expanded` 平分会把数值列撑得和文件名一样宽，
/// 窄弹窗里文件名反而被挤成两三行。
class _Table extends StatelessWidget {
  const _Table({required this.header, required this.rows});

  final List<String> header;
  final List<List<String>> rows;

  @override
  Widget build(BuildContext context) {
    final columnCount = [
      header.length,
      for (final row in rows) row.length,
    ].reduce((a, b) => a > b ? a : b);
    if (columnCount == 0) return const SizedBox.shrink();
    final all = [if (header.isNotEmpty) header, ...rows];
    return Container(
      decoration: BoxDecoration(
        color: AppDesignTokens.fieldFillOf(context),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var index = 0; index < all.length; index++) ...[
            if (index > 0)
              Divider(height: 8, thickness: 1, color: AppDesignTokens.dividerOf(context)),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var column = 0; column < columnCount; column++) ...[
                    if (column > 0) const SizedBox(width: 12),
                    Expanded(
                      // 首列吃两倍宽度：文件名比体积长得多，平分的话两边都放不下。
                      flex: column == 0 ? 2 : 1,
                      child: Text(
                        column < all[index].length ? all[index][column] : '',
                        textAlign: column == 0 ? TextAlign.start : TextAlign.end,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.4,
                          fontWeight: index == 0 && header.isNotEmpty ? FontWeight.w600 : FontWeight.w400,
                          color: index == 0 && header.isNotEmpty
                              ? AppDesignTokens.inkSubtleOf(context)
                              : AppDesignTokens.inkOf(context),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 围栏代码块与引用块：保留原始换行，等宽字体。
class _Verbatim extends StatelessWidget {
  const _Verbatim({required this.text, required this.isQuote});

  final String text;
  final bool isQuote;

  @override
  Widget build(BuildContext context) {
    final body = Text(
      text,
      style: TextStyle(
        fontSize: 12,
        height: 1.6,
        fontFamily: 'Consolas',
        color: AppDesignTokens.inkSubtleOf(context),
      ),
    );
    if (!isQuote) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppDesignTokens.fieldFillOf(context),
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: body,
      );
    }
    return Container(
      padding: const EdgeInsets.only(left: 12),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: AppDesignTokens.dividerOf(context), width: 2)),
      ),
      child: body,
    );
  }
}

/// 可点击的链接行：图标 + 文字，点开走系统浏览器。
class _LinkRow extends StatelessWidget {
  const _LinkRow({required this.label, required this.url});

  final String label;
  final String url;

  @override
  Widget build(BuildContext context) {
    final accent = AppDesignTokens.accentOf(context);
    return PressScale(
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        onTap: () => _open(context, url),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Symbols.open_in_new_rounded, size: 16, color: accent),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(fontSize: 13, height: 1.4, color: accent),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _open(BuildContext context, String url) async {
    final uri = Uri.tryParse(url);
    // 认不出的地址直接放弃：launchUrl 抛异常会从弹窗里冒出去，
    // 而这里只是「点了个链接」，不该让整个更新弹窗崩掉。
    if (uri == null || !uri.hasScheme) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (launched || !context.mounted) return;
    messenger?.showSnackBar(
      SnackBar(content: Text(AppLocalizations.of(context)!.openLinkFailed)),
    );
  }
}

/// 默认折叠的校验信息区：SHA256 与文件体积。
class _ChecksumSection extends StatefulWidget {
  const _ChecksumSection({required this.checksums});

  final List<ReleaseNoteChecksum> checksums;

  @override
  State<_ChecksumSection> createState() => _ChecksumSectionState();
}

class _ChecksumSectionState extends State<_ChecksumSection> {
  var _expanded = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Container(
      decoration: BoxDecoration(
        color: AppDesignTokens.fieldFillOf(context),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PressScale(
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.md),
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  children: [
                    Icon(Symbols.verified_rounded, size: 16, color: AppDesignTokens.inkMutedOf(context)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        l10n.checksumInfo,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppDesignTokens.inkSubtleOf(context)),
                      ),
                    ),
                    Text(
                      '${widget.checksums.length}',
                      style: TextStyle(fontSize: 12, color: AppDesignTokens.inkMutedOf(context)),
                    ),
                    const SizedBox(width: 4),
                    // 展开箭头自己转而不是换图标：两个图标切换会让箭头在展开瞬间
                    // 跳一下，转起来是连续的。
                    AnimatedRotation(
                      turns: _expanded ? .5 : 0,
                      duration: motionDuration(context, AppMotion.brief),
                      curve: AppMotion.standardCurve,
                      child: Icon(Symbols.expand_more_rounded, size: 18, color: AppDesignTokens.inkMutedOf(context)),
                    ),
                  ],
                ),
              ),
            ),
          ),
          // 折叠时干脆不建子树：校验信息里有 64 位长串，
          // 展开时也要限宽，窄弹窗里它必须能自己折行而不是把卡片撑宽。
          if (_expanded) ...[
            Divider(height: 1, thickness: 1, color: AppDesignTokens.dividerOf(context)),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var index = 0; index < widget.checksums.length; index++) ...[
                    if (index > 0) const SizedBox(height: 8),
                    _ChecksumRow(
                      label: widget.checksums[index].label,
                      value: widget.checksums[index].value,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 一条校验信息：文件名（可选）+ 等宽长串。
class _ChecksumRow extends StatelessWidget {
  const _ChecksumRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (label.isNotEmpty) ...[
        Text(
          label,
          style: TextStyle(fontSize: 12, height: 1.4, color: AppDesignTokens.inkOf(context)),
        ),
        const SizedBox(height: 2),
      ],
      // 长串用等宽 + `softWrap`：64 位十六进制没有断词机会，
      // 默认的 `Text` 在窄容器里会整串溢出而不是折行。
      Text(
        value,
        softWrap: true,
        style: TextStyle(
          fontSize: 11,
          height: 1.5,
          fontFamily: 'Consolas',
          color: AppDesignTokens.inkMutedOf(context),
        ),
      ),
    ],
  );
}
