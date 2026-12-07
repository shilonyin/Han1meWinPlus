/// 发布说明（GitHub Release body）的**受限 Markdown 解析器**。
///
/// ## 为什么自己解析而不是引 flutter_markdown
///
/// 弹窗只需要发布说明里实际会出现的那几种结构（分组标题、条目、两列表格、链接），
/// 引一个完整 Markdown 渲染库会带进一套用不上的样式体系，并且它的换行规则、
/// 表格内边距都不受本仓库的令牌约束（圆角、间距阶梯、三档文字色）。
///
/// ## 为什么解析器不认识任何 widget
///
/// 本文件不 import Flutter，产出的是纯数据（[ReleaseNoteBlock] 列表）。
/// 这样解析逻辑能在纯 Dart 单元测试里覆盖全部降级分支，不必搭 widget 树；
/// 渲染与排版归 [ReleaseNotesView]，两者互不牵制。
///
/// ## 支持与不支持
///
/// 支持：`#`~`####` 标题、`-`/`*`/`+` 条目、`1.` 有序条目、`> ` 引用、
/// 围栏代码块（``` 与 ~~~）、GFM 表格、`[文本](链接)` 与裸链接、
/// `**加粗**` / `` `行内代码` ``（去标记后按普通文字渲染）。
///
/// 不支持（遇到就**原样当文字**）：Setext 标题（`===` 下划线）、HTML 标签、
/// 脚注、任务列表勾选框、嵌套列表缩进层级（缩进条目并入上一条）、
/// 表格单元格内的对齐标记（`:---:` 只识别、不改变列对齐）。
///
/// ## 降级
///
/// 整个 body 一个块都认不出来时 [parseReleaseNotes] 返回 `null`，调用方据此退回纯文本。
/// 解析器宁可少认，也不能把认不出的结构渲染成空白（那会让用户以为更新说明是空的）。
library;

/// 一个渲染单元。渲染层只认这几种，不做二次判断。
sealed class ReleaseNoteBlock {
  const ReleaseNoteBlock();
}

/// `## 改进` 这类标题。[level] 是原文里的井号数（1~4）。
class ReleaseNoteHeading extends ReleaseNoteBlock {
  const ReleaseNoteHeading(this.text, this.level);

  final String text;
  final int level;

  @override
  String toString() => 'ReleaseNoteHeading($level, $text)';
}

/// 连续的条目合并成一个块，渲染成一张带圆点的列表。
class ReleaseNoteList extends ReleaseNoteBlock {
  const ReleaseNoteList(this.items);

  final List<String> items;

  @override
  String toString() => 'ReleaseNoteList($items)';
}

/// 一段正文。[text] 里已经去掉行内标记，链接单独放在 [links] 里。
class ReleaseNoteParagraph extends ReleaseNoteBlock {
  const ReleaseNoteParagraph(this.text, {this.links = const []});

  final String text;

  /// 这一段里出现的可点击链接（按出现顺序）。
  final List<ReleaseNoteLink> links;

  @override
  String toString() => 'ReleaseNoteParagraph($text, links: $links)';
}

/// 表格。[header] 为空表示原文没给表头行。
class ReleaseNoteTable extends ReleaseNoteBlock {
  const ReleaseNoteTable({required this.header, required this.rows});

  final List<String> header;
  final List<List<String>> rows;

  @override
  String toString() => 'ReleaseNoteTable($header, $rows)';
}

/// 围栏代码块 / 引用块等「原样保留换行」的文本。
class ReleaseNoteVerbatim extends ReleaseNoteBlock {
  const ReleaseNoteVerbatim(this.text, {this.isQuote = false});

  final String text;

  /// 原文是 `>` 引用：渲染层据此决定要不要加左边线。
  final bool isQuote;

  @override
  String toString() => 'ReleaseNoteVerbatim($text, quote: $isQuote)';
}

/// 一条可点击的链接。[label] 是给用户看的文字，[url] 是打开的地址。
class ReleaseNoteLink extends ReleaseNoteBlock {
  const ReleaseNoteLink(this.label, this.url);

  final String label;
  final String url;

  @override
  String toString() => 'ReleaseNoteLink($label, $url)';
}

/// 解析结果：块序列 + 是否识别出了结构化内容。
class ReleaseNotes {
  const ReleaseNotes(this.blocks, {this.hasStructure = true});

  /// 一个块都没有。
  static const ReleaseNotes empty = ReleaseNotes([], hasStructure: false);

  final List<ReleaseNoteBlock> blocks;

  /// 全文有没有识别出标题、列表或表格中的任意一种。
  ///
  /// 为假时调用方应退回纯文本显示。
  ///
  /// 只有段落和链接的 body 说明它不是本仓库 CI 生成的那种结构化说明，
  /// 结构化排版对它是负收益。
  final bool hasStructure;

  bool get isEmpty => blocks.isEmpty;

  @override
  String toString() => 'ReleaseNotes(${blocks.length} 块, hasStructure: $hasStructure)';
}

/// 表格单元格里的 SHA256 与体积这类校验信息。
class ReleaseNoteChecksum {
  const ReleaseNoteChecksum({required this.label, required this.value});

  final String label;
  final String value;

  @override
  String toString() => 'ReleaseNoteChecksum($label, $value)';
}

/// 解析 GitHub Release 的 body。
///
/// [body] 为空或只有空白时返回 [ReleaseNotes.empty]；全文认不出任何结构时返回 `null`。
///
/// 调用方据此退回纯文本。这里刻意**不用异常**表达降级，
/// 因为 body 格式由 CI 生成、随时可能变，格式变化不是错误状态。
ReleaseNotes? parseReleaseNotes(String body) {
  final lines = body.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
  final blocks = <ReleaseNoteBlock>[];
  var index = 0;

  while (index < lines.length) {
    final raw = lines[index];
    final trimmed = raw.trim();

    if (trimmed.isEmpty) {
      index++;
      continue;
    }

    // 围栏代码块优先：它内部的 `##` 和 `|` 都不是结构标记。
    final fence = _fence.firstMatch(trimmed);
    if (fence != null) {
      final marker = fence.group(1)!;
      final buffer = <String>[];
      index++;
      while (index < lines.length && !_isFenceEnd(lines[index], marker)) {
        buffer.add(lines[index]);
        index++;
      }
      // 收尾的围栏缺失时也要跳过已吃进去的行，否则会把代码块内容当正文再排一遍。
      if (index < lines.length) index++;
      final text = buffer.join('\n').trim();
      if (text.isNotEmpty) blocks.add(ReleaseNoteVerbatim(text));
      continue;
    }

    final heading = _heading.firstMatch(trimmed);
    if (heading != null) {
      blocks.add(ReleaseNoteHeading(_inline(heading.group(2)!.trim()), heading.group(1)!.length));
      index++;
      continue;
    }

    if (_isTableSeparator(trimmed)) {
      // 孤立的分隔行（前面没有表头）：没有表头就没法当表格，直接当文字。
      blocks.add(ReleaseNoteParagraph(_inline(trimmed)));
      index++;
      continue;
    }

    if (_looksLikeTableRow(trimmed)) {
      final rows = <List<String>>[];
      var header = <String>[];
      while (index < lines.length) {
        final line = lines[index].trim();
        if (line.isEmpty) break;
        if (_isTableSeparator(line)) {
          // 表头是分隔行上面那一行；已经吃到 rows 里就把它退出来。
          if (rows.isNotEmpty && header.isEmpty) header = rows.removeLast();
          index++;
          continue;
        }
        if (!_looksLikeTableRow(line)) break;
        rows.add(_splitRow(line));
        index++;
      }
      if (rows.isNotEmpty || header.isNotEmpty) {
        blocks.add(ReleaseNoteTable(header: header, rows: rows));
      }
      continue;
    }

    if (_bullet.firstMatch(trimmed) != null || _ordered.firstMatch(trimmed) != null) {
      final items = <String>[];
      while (index < lines.length) {
        final line = lines[index].trim();
        if (line.isEmpty) break;
        final match = _bullet.firstMatch(line) ?? _ordered.firstMatch(line);
        if (match != null) {
          items.add(_inline(match.group(1)!.trim()));
        } else if (items.isNotEmpty && _isContinuation(lines[index])) {
          // 续行（缩进的折行）并进上一条：GitHub 的条目正文常被 CI 折成多行，
          // 拆成两条会让一条说明看起来像两条。
          items[items.length - 1] = '${items.last} ${_inline(line)}';
        } else {
          break;
        }
        index++;
      }
      if (items.isNotEmpty) blocks.add(ReleaseNoteList(items));
      continue;
    }

    if (_quote.hasMatch(trimmed)) {
      final buffer = <String>[];
      while (index < lines.length) {
        final line = lines[index].trim();
        if (!_quote.hasMatch(line)) break;
        buffer.add(_quote.firstMatch(line)!.group(1)!.trim());
        index++;
      }
      final text = buffer.join('\n').trim();
      if (text.isNotEmpty) blocks.add(ReleaseNoteVerbatim(text, isQuote: true));
      continue;
    }

    // 普通段落：连续非空行合成一段，遇到任何结构标记就收尾。
    final buffer = <String>[];
    while (index < lines.length) {
      final line = lines[index];
      final lineTrimmed = line.trim();
      if (lineTrimmed.isEmpty) break;
      if (buffer.isNotEmpty && _startsNewBlock(lineTrimmed)) break;
      buffer.add(lineTrimmed);
      index++;
    }

    // 「标签 + 一条链接」的独立行（CI 生成的 `**完整对比**: https://...`）单独成块。
    // 只在整段就这一行时才拆：段落中间夹着网址时拆开会把一句话拦腰截断，
    // 那种情况让链接留在段落里即可。
    if (buffer.length == 1) {
      final labeled = _labeledLinkLine.firstMatch(buffer.single);
      if (labeled != null) {
        blocks.add(
          ReleaseNoteLink(_stripTrailingColon(labeled.group(1)!), labeled.group(2)!),
        );
        continue;
      }
      final only = _onlyLinkLine.firstMatch(buffer.single);
      if (only != null) {
        blocks.add(ReleaseNoteLink(only.group(1)!, only.group(1)!));
        continue;
      }
    }

    final links = <ReleaseNoteLink>[];
    final text = _inlineWithLinks(buffer.join(' '), links);
    if (text.trim().isEmpty && links.isEmpty) continue;
    if (text.trim().isEmpty) {
      // 去掉标记后只剩链接本身，没有可留的正文。
      for (final link in links) {
        blocks.add(link);
      }
      continue;
    }
    blocks.add(ReleaseNoteParagraph(text, links: links));
  }

  if (blocks.isEmpty) return ReleaseNotes.empty;
  final hasStructure = blocks.any(
    (block) =>
        block is ReleaseNoteHeading ||
        block is ReleaseNoteList ||
        block is ReleaseNoteTable ||
        block is ReleaseNoteVerbatim,
  );
  return ReleaseNotes(blocks, hasStructure: hasStructure);
}

/// 从块序列里挑出「校验信息」：SHA256、文件体积这类**核对下载完整性**才需要看的内容。
///
/// 命中两类来源：表格里含 SHA256 列的单元格，以及正文里独立的 64 位十六进制串。
/// 折叠的判断故意放得宽（宁可多收一列）。
///
/// 用户默认看不到这块，收多了只是折叠区多一行。
/// 收少了会让 64 位长串平铺出去把版面撑乱，那正是这次要修的问题。
///
/// 返回 [ReleaseNoteChecksum] 列表与**剔除这些单元格之后**的块序列。
({List<ReleaseNoteChecksum> checksums, List<ReleaseNoteBlock> rest}) splitChecksums(
  List<ReleaseNoteBlock> blocks,
) {
  final checksums = <ReleaseNoteChecksum>[];
  final rest = <ReleaseNoteBlock>[];
  for (final block in blocks) {
    if (block is ReleaseNoteTable) {
      // 校验列与体积列各自独立判断：截图里 `| 文件 | 体积 |` 那张表根本没有 SHA256，
      // 只因为没有校验列就整张放过，会让体积仍然平铺在外面。
      final digestColumn = _digestColumnOf(block);
      final sizeColumn = _sizeColumnOf(block);
      if (digestColumn < 0 && sizeColumn < 0) {
        rest.add(block);
        continue;
      }
      final kept = <List<String>>[];
      for (final row in block.rows) {
        final label = row.isEmpty ? '' : row.first;
        final digest = digestColumn >= 0 && digestColumn < row.length ? row[digestColumn] : '';
        final size = sizeColumn >= 0 && sizeColumn < row.length ? row[sizeColumn] : '';
        final parts = <String>[if (size.isNotEmpty) size, if (digest.isNotEmpty) digest];
        if (parts.isNotEmpty) {
          checksums.add(ReleaseNoteChecksum(label: label, value: parts.join('  ')));
        }
        // 第一列是文件名，本来就要留在表格里给用户看「有哪些文件」。
        kept.add([
          for (var column = 0; column < row.length; column++)
            if (column != digestColumn && column != sizeColumn) row[column],
        ]);
      }
      final headerKept = [
        for (var column = 0; column < block.header.length; column++)
          if (column != digestColumn && column != sizeColumn) block.header[column],
      ];
      if (kept.any((row) => row.any((cell) => cell.trim().isNotEmpty))) {
        rest.add(ReleaseNoteTable(header: headerKept, rows: kept));
      }
      continue;
    }
    if (block is ReleaseNoteVerbatim && !block.isQuote) {
      // 代码块里出现 64 位十六进制：这就是 CI 生成的校验块，整块收走。
      if (_digest.hasMatch(block.text)) {
        for (final line in block.text.split('\n')) {
          final trimmed = line.trim();
          if (trimmed.isEmpty) continue;
          checksums.add(
            ReleaseNoteChecksum(label: '', value: _stripDigestPrefix(trimmed)),
          );
        }
        continue;
      }
    }
    if (block is ReleaseNoteParagraph && _digest.hasMatch(block.text)) {
      // 正文里直接平铺的 SHA256（截图里就是这种：`文件名` 一行、`hash` 一行）。
      //
      // 段落解析时已经用空格把折行合成了一句，所以这里按**词**切而不是按行：
      // `Han1meWinPlus-Setup.exe 5b2a…` 中间那个空格就是原来的换行。
      // 按词扫能让「文件名当标签、hash 当值」这个配对在合并之后仍然成立。
      final kept = <String>[];
      var pendingLabel = '';
      for (final token in block.text.split(RegExp(r'\s+'))) {
        final trimmed = token.trim();
        if (trimmed.isEmpty) continue;
        if (_digest.hasMatch(trimmed)) {
          checksums.add(
            ReleaseNoteChecksum(label: pendingLabel, value: _stripDigestPrefix(trimmed)),
          );
          pendingLabel = '';
          continue;
        }
        if (_looksLikeFileName(trimmed)) {
          // 文件名先挂住，等后面那串 hash；后面不是 hash 就还回正文。
          pendingLabel = trimmed;
          continue;
        }
        if (pendingLabel.isNotEmpty) {
          kept.add(pendingLabel);
          pendingLabel = '';
        }
        kept.add(trimmed);
      }
      if (pendingLabel.isNotEmpty) kept.add(pendingLabel);
      final text = kept.join(' ').trim();
      if (text.isNotEmpty) rest.add(ReleaseNoteParagraph(text));
      continue;
    }
    rest.add(block);
  }
  return (checksums: checksums, rest: rest);
}

// ---- 行内标记 ----

/// 去掉行内标记，只留可读文字。链接的地址另由 [_inlineWithLinks] 收集。
String _inline(String value) {
  final links = <ReleaseNoteLink>[];
  return _inlineWithLinks(value, links).trim();
}

/// 处理行内的链接、加粗、行内代码，返回可读文本，并把链接写进 [out]。
///
/// 链接的占位：Markdown 链接先替换成一个不会与正文冲突的哨兵串，收尾时再换回可读文字。
///
/// 这样 `**完整对比**: https://...` 能拿到「完整对比」这段文字和那条链接，
/// 而不是把 URL 原样留在正文里。
String _inlineWithLinks(String value, List<ReleaseNoteLink> out) {
  final sentinels = <String>[];
  var text = value;

  // `[标签](地址)`：标签里可能有空格与中文，地址里可能有括号（GitHub 的 compare 链接没有）。
  text = text.replaceAllMapped(
    _markdownLink,
    (match) {
      final label = match.group(1)!.trim();
      final url = match.group(2)!.trim();
      final index = sentinels.length;
      sentinels.add(label.isEmpty ? url : label);
      out.add(ReleaseNoteLink(label.isEmpty ? url : label, url));
      return '\u0000$index\u0000';
    },
  );

  // `<https://...>`：尖括号包起来的裸链接。
  text = text.replaceAllMapped(_angleLink, (match) {
    final url = match.group(1)!.trim();
    final index = sentinels.length;
    sentinels.add(url);
    out.add(ReleaseNoteLink(url, url));
    return '\u0000$index\u0000';
  });

  // 裸链接：`https://github.com/a/b/compare/v1...v2` 这类没有标签的地址。
  text = text.replaceAllMapped(_bareLink, (match) {
    final url = match.group(0)!;
    final index = sentinels.length;
    sentinels.add(url);
    out.add(ReleaseNoteLink(url, url));
    return '\u0000$index\u0000';
  });

  // 加粗 / 斜体 / 行内代码：只去标记，不改变层级。
  // 层级由渲染层按块类型决定，这里再分「加粗」反而会多出第二种字体权重。
  text = text
      .replaceAllMapped(_bold, (match) => match.group(1)!)
      .replaceAllMapped(_codeSpan, (match) => match.group(1)!)
      .replaceAllMapped(_italic, (match) => match.group(1)!);

  // 换回可读文字。
  for (var index = 0; index < sentinels.length; index++) {
    text = text.replaceAll('\u0000$index\u0000', sentinels[index]);
  }
  return text;
}

/// 把「整段只有一条链接」之外的段落链接剥离出来，方便渲染层把链接单独排一行。
///
/// 只处理 `[ReleaseNoteParagraph]`；标题里的链接保持原样（标题不该带可点区域）。
List<ReleaseNoteBlock> expandParagraphLinks(List<ReleaseNoteBlock> blocks) {
  final result = <ReleaseNoteBlock>[];
  for (final block in blocks) {
    if (block is ReleaseNoteParagraph && block.links.isNotEmpty) {
      result.add(ReleaseNoteParagraph(block.text));
      for (final link in block.links) {
        result.add(link);
      }
      continue;
    }
    result.add(block);
  }
  return result;
}

// ---- 正则与判定 ----

final RegExp _fence = RegExp(r'^(`{3,}|~{3,})');
final RegExp _heading = RegExp(r'^(#{1,6})\s+(.+?)\s*#*$');
final RegExp _bullet = RegExp(r'^[-*+]\s+(.+)$');
final RegExp _ordered = RegExp(r'^\d{1,3}[.)]\s+(.+)$');
final RegExp _quote = RegExp(r'^>\s?(.*)$');
final RegExp _tableSeparator = RegExp(r'^\|?\s*:?-{1,}:?\s*(\|\s*:?-{1,}:?\s*)*\|?$');
final RegExp _markdownLink = RegExp(r'\[([^\]]*)\]\(([^)\s]+)\)');
final RegExp _angleLink = RegExp(r'<((?:https?|mailto):[^>\s]+)>');
final RegExp _bareLink = RegExp(r'(?:https?|mailto)://[^\s<>()\[\]"`]+[^\s<>()\[\]"`.,;:!?]');
final RegExp _bold = RegExp(r'\*\*([^*]+)\*\*');
final RegExp _italic = RegExp(r'(?<!\*)\*([^*\s][^*]*)\*(?!\*)');
final RegExp _codeSpan = RegExp(r'`([^`]+)`');

/// 「标签 + 一条裸链接」独占一行：`完整对比: https://…`。
///
/// 标签只允许中英文、数字、空格与常见分隔符，且不超过 24 个字符。
/// 放宽的话，`正文里提到一个网址 https://…` 也会被误判成链接行。
final RegExp _labeledLinkLine = RegExp(
  r'^[\*_`\s]*([\u4e00-\u9fffA-Za-z0-9 ·\-_/]{1,24})[\*_`\s]*[:：]?\s*'
  r'<?((?:https?|mailto)://[^\s<>()\[\]"`]+[^\s<>()\[\]"`.,;:!?])>?$',
);

/// 整行只有一条裸链接（可以带尖括号）。
final RegExp _onlyLinkLine = RegExp(r'^<?((?:https?|mailto)://[^\s<>()\[\]"`]+[^\s<>()\[\]"`.,;:!?])>?$');

/// 64 位十六进制（SHA256）。允许前后有 `sha256:` 前缀与空白。
final RegExp _digest = RegExp(r'\b[0-9a-fA-F]{64}\b');

bool _isFenceEnd(String line, String marker) {
  final trimmed = line.trim();
  if (!trimmed.startsWith(marker[0])) return false;
  return RegExp('^${RegExp.escape(marker[0])}{${marker.length},}\$').hasMatch(trimmed);
}

/// 这一行是不是「会开启一个新块」的结构标记（段落收尾用）。
bool _startsNewBlock(String trimmed) =>
    _fence.hasMatch(trimmed) ||
    _heading.hasMatch(trimmed) ||
    _bullet.hasMatch(trimmed) ||
    _ordered.hasMatch(trimmed) ||
    _quote.hasMatch(trimmed) ||
    _looksLikeTableRow(trimmed) ||
    _isTableSeparator(trimmed);

/// 表格行：至少两个 `|`，且不是分隔行。
bool _looksLikeTableRow(String trimmed) {
  if (!_tableSeparator.hasMatch(trimmed)) {
    return trimmed.contains('|') && trimmed.indexOf('|') != trimmed.lastIndexOf('|');
  }
  return false;
}

bool _isTableSeparator(String trimmed) =>
    trimmed.contains('-') && _tableSeparator.hasMatch(trimmed);

/// 条目的续行：原文行首有缩进（两个空格或一个 tab）。
bool _isContinuation(String rawLine) =>
    rawLine.startsWith('  ') || rawLine.startsWith('\t');

List<String> _splitRow(String line) {
  var body = line.trim();
  if (body.startsWith('|')) body = body.substring(1);
  if (body.endsWith('|')) body = body.substring(0, body.length - 1);
  return body.split('|').map((cell) => _inline(cell.trim())).toList(growable: false);
}

/// 表头或首行里哪一列是 SHA256。找不到返回 -1。
int _digestColumnOf(ReleaseNoteTable table) {
  final probe = table.header.isNotEmpty ? table.header : (table.rows.isNotEmpty ? table.rows.first : const <String>[]);
  for (var index = 0; index < probe.length; index++) {
    final cell = probe[index].toLowerCase();
    if (cell.contains('sha256') || cell.contains('sha-256') || cell.contains('checksum') || cell.contains('校验')) {
      return index;
    }
  }
  // 表头没写名字时按内容判：整列都是 64 位十六进制。
  for (var column = 0; column < probe.length; column++) {
    final cells = [
      for (final row in table.rows)
        if (column < row.length) row[column],
    ];
    if (cells.isNotEmpty && cells.every((cell) => _digest.hasMatch(cell))) return column;
  }
  return -1;
}

/// 表头里哪一列是体积。找不到返回 -1。
int _sizeColumnOf(ReleaseNoteTable table) {
  for (var index = 0; index < table.header.length; index++) {
    final cell = table.header[index].toLowerCase();
    if (cell.contains('体积') || cell.contains('大小') || cell.contains('size') || cell.contains('size')) {
      return index;
    }
  }
  return -1;
}

bool _looksLikeFileName(String value) {
  final lower = value.toLowerCase();
  return lower.endsWith('.exe') ||
      lower.endsWith('.zip') ||
      lower.endsWith('.msi') ||
      lower.endsWith('.apk') ||
      lower.endsWith('.dmg') ||
      lower.endsWith('.tar.gz');
}

String _stripDigestPrefix(String value) {
  final match = _digest.firstMatch(value);
  return match != null ? match.group(0)! : value;
}

/// 链接标签末尾的冒号去掉：`完整对比:` 显示成「完整对比」更好读。
String _stripTrailingColon(String value) {
  final trimmed = value.trim();
  if (trimmed.endsWith(':') || trimmed.endsWith('：')) {
    return trimmed.substring(0, trimmed.length - 1).trim();
  }
  return trimmed;
}
