import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/remote/release_notes.dart';

/// 发布说明解析器的结构与降级覆盖。
///
/// 三条降级路径（空 body、纯文本 body、格式不认识的 body）是这个解析器最要紧的
/// 保证：body 由 CI 生成、格式随时可能变，解析器认不出时必须让调用方退回纯文本，
/// 既不能崩，也不能渲染成空白 —— 用户会以为更新说明是空的。
void main() {
  /// 截图里那份 v2.0.1 的发布说明结构（`##` 分组 + 条目 + 两列表格 + 平铺 SHA256）。
  const standardBody = '''
## Han1meWinPlus v2.0.1

已经在运行旧版本？应用内会自动提示更新，也可在 设置 → 关于 手动检查。

## 改进

- 清单缓存加字节上限，keepAlive 改成有限期
- 16 处封面补齐解码宽度，消除 3.6~19.7 倍超采样

## 修复

- 分类页统计改显示已加载条数，诊断页去掉已移除的 AV 源域名

完整对比: v2.0.0...v2.0.1

## 下载

### 文件

| 文件 | 体积 |
| --- | --- |
| Han1meWinPlus-Setup.exe | 29.73 MB |
| Han1meWinPlus-windows-x64.zip | 40.42 MB |

### SHA256

Han1meWinPlus-Setup.exe
5b2ad2a3f8ff763fdc0d951a6aa7175e200a7e5846873c887e078f40c8ec86f3
Han1meWinPlus-windows-x64.zip
6eff3347a50de192d6964e47c6442c4da809e7ef95c8f01555d056fe949904af

## 系统要求

Windows 10（1809 及以上）/ Windows 11，64 位。
''';

  group('标准 body：标题 + 列表 + 表格 + SHA256 折叠', () {
    test('识别出标题、列表、表格三种结构', () {
      final notes = parseReleaseNotes(standardBody);
      expect(notes, isNotNull);
      expect(notes!.hasStructure, isTrue, reason: '标准 body 必须走结构化渲染，不能退回纯文本');

      final headings = notes.blocks.whereType<ReleaseNoteHeading>().toList();
      expect(
        headings.map((h) => h.text),
        containsAll(<String>['Han1meWinPlus v2.0.1', '改进', '修复', '下载', '系统要求']),
      );
      // `### 文件` 是次级标题，层级号要留住，渲染层据此降一档字重。
      expect(headings.firstWhere((h) => h.text == '文件').level, 3);
      expect(headings.firstWhere((h) => h.text == '改进').level, 2);

      final lists = notes.blocks.whereType<ReleaseNoteList>().toList();
      expect(lists.length, 2, reason: '「改进」与「修复」各是一个条目块');
      expect(lists.first.items, hasLength(2));
      expect(lists.first.items.first, '清单缓存加字节上限，keepAlive 改成有限期');
      // 条目前面的 `- ` 标记要去掉，圆点由渲染层画。
      expect(lists.every((list) => list.items.every((item) => !item.startsWith('-'))), isTrue);

      final tables = notes.blocks.whereType<ReleaseNoteTable>().toList();
      expect(tables, hasLength(1));
      expect(tables.single.header, ['文件', '体积']);
      expect(tables.single.rows, hasLength(2));
      expect(tables.single.rows.first, ['Han1meWinPlus-Setup.exe', '29.73 MB']);
    });

    test('SHA256 与体积被收进校验信息，正文里不再平铺长串', () {
      final notes = parseReleaseNotes(standardBody)!;
      final split = splitChecksums(notes.blocks);

      expect(split.checksums, isNotEmpty, reason: '64 位长串必须收进折叠区，否则会撑乱版面');
      expect(
        split.checksums.map((c) => c.value).join('\n'),
        contains('5b2ad2a3f8ff763fdc0d951a6aa7175e200a7e5846873c887e078f40c8ec86f3'),
      );
      expect(
        split.checksums.map((c) => c.value).join('\n'),
        contains('6eff3347a50de192d6964e47c6442c4da809e7ef95c8f01555d056fe949904af'),
      );
      // 文件名要留在折叠区当标签，否则用户不知道这串 hash 对应哪个文件。
      expect(
        split.checksums.map((c) => c.label),
        containsAll(<String>['Han1meWinPlus-Setup.exe', 'Han1meWinPlus-windows-x64.zip']),
      );

      // 留在正文里的部分不能还带着 64 位长串。
      final remaining = split.rest
          .map((block) => switch (block) {
                ReleaseNoteHeading(:final text) => text,
                ReleaseNoteList(:final items) => items.join('\n'),
                ReleaseNoteParagraph(:final text) => text,
                ReleaseNoteTable(:final header, :final rows) => [...header, ...rows.expand((r) => r)].join('\n'),
                ReleaseNoteVerbatim(:final text) => text,
                ReleaseNoteLink(:final label, :final url) => '$label $url',
                ReleaseNoteChecksum(:final label, :final value) => '$label $value',
              })
          .join('\n');
      expect(remaining, isNot(contains('5b2ad2a3f8ff763fdc0d951a6aa7175e200a7e5846873c887e078f40c8ec86f3')));
      expect(remaining, isNot(contains('6eff3347a50de192d6964e47c6442c4da809e7ef95c8f01555d056fe949904af')));
      // 体积列也被收走了，表格里只剩文件名一列。
      final keptTable = split.rest.whereType<ReleaseNoteTable>().single;
      expect(keptTable.rows.every((row) => row.length == 1), isTrue);
    });

    test('`完整对比: v2.0.0...v2.0.1` 这类文字段不崩', () {
      final notes = parseReleaseNotes(standardBody)!;
      final paragraph = notes.blocks.whereType<ReleaseNoteParagraph>().toList();
      expect(paragraph, isNotEmpty);
      // 段里不该残留 Markdown 的加粗标记。
      expect(paragraph.every((p) => !p.text.contains('**')), isTrue);
    });

    test('CI 当前生成的三列表格（文件 / 体积 / SHA256）同样被拆开', () {
      const ciBody = '''
## 下载

| 文件 | 体积 | SHA256 |
| --- | --- | --- |
| Han1meWinPlus-Setup.exe | 29.73 MB | 5b2ad2a3f8ff763fdc0d951a6aa7175e200a7e5846873c887e078f40c8ec86f3 |
| Han1meWinPlus-windows-x64.zip | 40.42 MB | 6eff3347a50de192d6964e47c6442c4da809e7ef95c8f01555d056fe949904af |
''';
      final notes = parseReleaseNotes(ciBody)!;
      expect(notes.hasStructure, isTrue);
      final split = splitChecksums(notes.blocks);
      expect(split.checksums, hasLength(2));
      // 体积和校验值合并成一条，文件名当标签。
      expect(split.checksums.first.label, 'Han1meWinPlus-Setup.exe');
      expect(split.checksums.first.value, contains('29.73 MB'));
      expect(split.checksums.first.value, contains('5b2ad2a3f8ff763fdc0d951a6aa7175e200a7e5846873c887e078f40c8ec86f3'));
      expect(split.rest.whereType<ReleaseNoteTable>().single.rows, hasLength(2));
    });

    test('`完整对比` 的 Markdown 链接被识别成可点击的链接', () {
      const body = '## 下载\n\n**完整对比**: https://github.com/a/b/compare/v1.0.0...v2.0.0';
      final notes = parseReleaseNotes(body)!;
      final links = notes.blocks.whereType<ReleaseNoteLink>().toList();
      expect(links, hasLength(1));
      expect(links.single.url, 'https://github.com/a/b/compare/v1.0.0...v2.0.0');
      // 链接文字取标签（`完整对比`），地址不留在正文里。
      expect(links.single.label, '完整对比');
    });
  });

  group('降级路径：不崩、不空白', () {
    test('空 body 返回空结果，调用方据此用替代文案', () {
      expect(parseReleaseNotes(''), same(ReleaseNotes.empty));
      expect(parseReleaseNotes('   \n\n  \n'), same(ReleaseNotes.empty));
      final empty = parseReleaseNotes('')!;
      expect(empty.isEmpty, isTrue);
      expect(empty.hasStructure, isFalse);
      // 空结果上再拆一次校验信息也不能抛。
      expect(splitChecksums(empty.blocks).checksums, isEmpty);
      expect(splitChecksums(empty.blocks).rest, isEmpty);
    });

    test('纯文本 body（没有标题/列表/表格）标记为无结构，退回纯文本', () {
      const plain = '这次更新修了一些问题，具体见发布页。\n第二行说明。';
      final notes = parseReleaseNotes(plain);
      expect(notes, isNotNull, reason: '纯文本不该解析失败，只是没有结构可排');
      expect(notes!.hasStructure, isFalse, reason: 'hasStructure 为假时渲染层退回纯文本');
      expect(notes.blocks, isNotEmpty, reason: '降级不能变成空白');
      final text = notes.blocks.whereType<ReleaseNoteParagraph>().map((p) => p.text).join('\n');
      expect(text, contains('这次更新修了一些问题'));
      expect(text, contains('第二行说明'));
      expect(splitChecksums(notes.blocks).checksums, isEmpty);
    });

    test('格式不认识的 body（HTML / Setext / 脚注）不崩，仍能拿到文字', () {
      const weird = '''
<h2>HTML 标题</h2>
<p>段落 <b>加粗</b></p>

Setext 标题
===========

脚注[^1]

[^1]: 脚注内容
''';
      // 不抛异常是这条测试的主要目的。
      final notes = parseReleaseNotes(weird);
      expect(notes, isNotNull);
      final all = notes!.blocks
          .map((block) => switch (block) {
                ReleaseNoteHeading(:final text) => text,
                ReleaseNoteList(:final items) => items.join(' '),
                ReleaseNoteParagraph(:final text) => text,
                ReleaseNoteTable(:final header, :final rows) => [...header, ...rows.expand((r) => r)].join(' '),
                ReleaseNoteVerbatim(:final text) => text,
                ReleaseNoteLink(:final label, :final url) => '$label $url',
                ReleaseNoteChecksum(:final label, :final value) => '$label $value',
              })
          .join('\n');
      expect(all, isNotEmpty, reason: '认不出的语法要原样当文字，不能渲染成空白');
      expect(all, contains('Setext 标题'));
      expect(splitChecksums(notes.blocks).checksums, isEmpty);
    });

    test('畸形输入不抛：未闭合围栏、孤立分隔行、单列表格、空表格', () {
      for (final body in <String>[
        '```dart\nvoid main() {}\n',
        '| --- | --- |',
        '| 只有一列 |',
        '| 文件 | 体积 |\n| --- | --- |\n',
        '# \n##\n###',
        '||||||',
        '| 文件 | 体积 |\n| --- | --- |\n| a |',
        '>>> 嵌套引用',
        '- \n- \n- ',
        '1. \n2. ',
      ]) {
        expect(
          () => parseReleaseNotes(body),
          returnsNormally,
          reason: '畸形 body 不该让更新弹窗崩掉：${body.replaceAll('\n', r'\n')}',
        );
        final notes = parseReleaseNotes(body);
        if (notes != null) {
          expect(
            () => splitChecksums(notes.blocks),
            returnsNormally,
            reason: '畸形 body 的校验拆分也不该崩：${body.replaceAll('\n', r'\n')}',
          );
        }
      }
    });

    test('只有链接的 body 也算有内容，不会被当成空白', () {
      const body = 'https://github.com/a/b/releases/tag/v2.0.1';
      final notes = parseReleaseNotes(body);
      expect(notes, isNotNull);
      expect(notes!.isEmpty, isFalse);
      expect(notes.blocks.whereType<ReleaseNoteLink>(), hasLength(1));
    });
  });

  group('行内标记', () {
    test('加粗与行内代码只去标记，不留符号', () {
      final notes = parseReleaseNotes('**系统要求**：装到 `Program Files` 目录。')!;
      final text = notes.blocks.whereType<ReleaseNoteParagraph>().single.text;
      expect(text, '系统要求：装到 Program Files 目录。');
    });

    test('`[标签](地址)` 链接的地址不留在正文里', () {
      final notes = parseReleaseNotes('见 [发布页](https://example.com/r) 了解详情。')!;
      final paragraph = notes.blocks.whereType<ReleaseNoteParagraph>().single;
      expect(paragraph.text, contains('发布页'));
      expect(paragraph.text, isNot(contains('https://example.com/r')));
      expect(paragraph.links.single.url, 'https://example.com/r');
      expect(paragraph.links.single.label, '发布页');
    });

    test('条目里的续行并入上一条，不拆成两条', () {
      const body = '- 第一条说明\n  接着上一条\n- 第二条';
      final notes = parseReleaseNotes(body)!;
      final list = notes.blocks.whereType<ReleaseNoteList>().single;
      expect(list.items, hasLength(2));
      expect(list.items.first, '第一条说明 接着上一条');
    });

    test('围栏代码块里的井号与竖线不被当成结构', () {
      const body = '```\n## 这不是标题\n| 也不是 | 表格 |\n```';
      final notes = parseReleaseNotes(body)!;
      expect(notes.blocks.whereType<ReleaseNoteHeading>(), isEmpty);
      expect(notes.blocks.whereType<ReleaseNoteTable>(), isEmpty);
      final verbatim = notes.blocks.whereType<ReleaseNoteVerbatim>().single;
      expect(verbatim.text, contains('## 这不是标题'));
      expect(verbatim.isQuote, isFalse);
    });
  });
}
