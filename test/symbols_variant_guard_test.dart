import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 守卫：图标只用 `Symbols.*_rounded`。
///
/// ## 背景
///
/// `AGENTS.md` 的「提交前本地代码审查」要求逐项核对「Symbols 图标风格」，
/// `.opencodereview/rule.json` 也写了「全项目只用 rounded 风格；不写
/// `*_outlined` / `*_border` / `*_outline` 变体」—— 但**没有任何测试管这条**。
/// 靠人工核对必然漏：全仓 278 个文件、几千处 `Symbols.xxx`。
///
/// `emoji_icon_guard_test` 只查 emoji 字符，不管 Symbols 的变体后缀。
///
/// ## 判定
///
/// `Symbols` 的变体后缀是**互斥**的：`foo_rounded` / `foo_outlined` /
/// `foo_sharp` / `foo_rounded` 等。规则是「只用 `_rounded`」，所以其余变体
/// 一律不许出现。
///
/// 注意区分**数字后缀**与变体后缀：`Symbols.brightness_6_rounded`、
/// `Symbols.forward_10_rounded` 里的 `_6_` / `_10_` 是图标名的一部分，
/// 结尾的 `_rounded` 才是变体 —— 判定只看**最后一个**下划线段。
void main() {
  /// 非 rounded 的变体后缀。
  final banned = RegExp(
    r'Symbols\.[a-z0-9_]*_(outlined|sharp|border|outline|twotone|fill)\b',
  );

  List<File> dartFiles() => Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList();

  test('没有非 rounded 的 Symbols 变体', () {
    final hits = <String>[];
    for (final file in dartFiles()) {
      final lines = file.readAsLinesSync();
      for (final (index, line) in lines.indexed) {
        // 注释里讨论变体名不算（守卫自己的文档就提到 `_outlined`）。
        final code = line.split('//').first;
        for (final match in banned.allMatches(code)) {
          hits.add('${file.path}:${index + 1}: ${match.group(0)}');
        }
      }
    }
    expect(
      hits,
      isEmpty,
      reason: '全项目图标只用 `Symbols.*_rounded`，不写 outlined / sharp / border '
          '等变体（见 AGENTS.md 与 .opencodereview/rule.json）：\n${hits.join('\n')}',
    );
  });

  test('守卫规则本身有效（正例与反例）', () {
    // 该报的。
    expect(banned.hasMatch('Icons.add(Symbols.add_outlined)'), isTrue);
    expect(banned.hasMatch('Symbols.favorite_border'), isTrue);
    expect(banned.hasMatch('Symbols.delete_outline'), isTrue);
    expect(banned.hasMatch('Symbols.foo_sharp'), isTrue);
    // 不该报的：rounded 变体、以及名字里带数字后缀的。
    expect(banned.hasMatch('Symbols.add_rounded'), isFalse);
    expect(banned.hasMatch('Symbols.brightness_6_rounded'), isFalse);
    expect(banned.hasMatch('Symbols.forward_10_rounded'), isFalse);
    expect(banned.hasMatch('Symbols.favorite_border_rounded'), isFalse);
    // 注释里提到不算（调用方按 `line.split('//').first` 取代码部分）。
    expect(banned.hasMatch('// Symbols.add_outlined 是反例'), isTrue,
        reason: '这条断言验证的是正则本身；扫描时注释已被剥掉');
  });
}
