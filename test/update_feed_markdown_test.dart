// 回归：Atom feed 的 HTML body 转出的 Markdown 必须能被解析出结构。
//
// 背景（用户截图反馈）：更新弹窗里所有内容挤成一团，没有任何层级。
// 根因在 `update_checker.dart` 的 `_htmlToText` —— GitHub API 额度用尽时走
// `releases.atom` 兜底，那条路的 body 是 HTML，而旧实现只取 `body.text`，
// `<h2>` / `<ul><li>` / `<table>` 的层级全丢，`parseReleaseNotes` 于是判定
// 「没有结构」退回纯文本。
//
// `_htmlToText` 是私有的、测试进不去，所以这里验证的是它的输出契约：
// feed 风格的结构化 Markdown 必须被 `parseReleaseNotes` 认出来。
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/remote/release_notes.dart';

void main() {
  group('feed 风格的结构化 Markdown 能被解析出层级', () {
    test('标题', () {
      final parsed = parseReleaseNotes('## 改进\n\n正文')!;
      expect(parsed.hasStructure, isTrue);
      expect(parsed.blocks.whereType<ReleaseNoteHeading>(), isNotEmpty);
    });

    test('列表', () {
      final parsed = parseReleaseNotes('- 第一条\n- 第二条')!;
      expect(parsed.blocks.whereType<ReleaseNoteList>(), isNotEmpty);
    });

    test('带分隔行的表格', () {
      final parsed = parseReleaseNotes(
        '| 文件 | 体积 |\n| --- | --- |\n| Setup.exe | 29.73 MB |',
      )!;
      // 分隔行必须写出来，否则 parseReleaseNotes 认不出表格。
      expect(parsed.blocks.whereType<ReleaseNoteTable>(), isNotEmpty);
    });

    test('「标签 + 链接」独占一行时单独成块（CI 生成的完整对比）', () {
      final parsed = parseReleaseNotes('**完整对比**: https://example.com/compare')!;
      expect(parsed.blocks.whereType<ReleaseNoteLink>(), isNotEmpty);
    });

    test('段落中间夹的链接留在段落里，不把句子拦腰截断', () {
      final parsed = parseReleaseNotes('详见 https://example.com/x 这个页面')!;
      expect(parsed.blocks.whereType<ReleaseNoteLink>(), isEmpty);
      expect(parsed.blocks.whereType<ReleaseNoteParagraph>(), isNotEmpty);
    });

    test('空 body 给出 empty 而不是崩', () {
      expect(parseReleaseNotes('')?.blocks ?? const [], isEmpty);
      expect(parseReleaseNotes('   \n  ')?.blocks ?? const [], isEmpty);
    });

    test('真实 v2.0.1 的 feed 结构：标题 + 列表 + 表格都认得出', () {
      const md = '''
## Han1meWinPlus v2.0.1

已经在运行旧版本？应用内会自动提示更新。

## 改进

- 清单缓存加字节上限
- 16 处封面补齐解码宽度

## 下载

| 文件 | 体积 |
| --- | --- |
| Han1meWinPlus-Setup.exe | 29.73 MB |''';

      final parsed = parseReleaseNotes(md)!;
      expect(parsed.hasStructure, isTrue, reason: '转完必须认得出结构，否则又退回纯文本');
      expect(parsed.blocks.whereType<ReleaseNoteHeading>().length, greaterThanOrEqualTo(3));
      expect(parsed.blocks.whereType<ReleaseNoteList>(), isNotEmpty);
      expect(parsed.blocks.whereType<ReleaseNoteTable>(), isNotEmpty);
    });
  });
}
