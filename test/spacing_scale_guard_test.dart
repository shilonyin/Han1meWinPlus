import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 守卫：间距值要落在 4 基阶梯上（另含 6/10 半档与 2 的微调）。
///
/// 全库曾散着大量不在阶梯上的间距——14、18 是两个主要漂移，另有几十个
/// 1/3/5/7/9 这种「差 1-2px」的补丁值。视觉上的「有些靠太近、有些靠太远」，
/// 根源不是单个值难看，而是**没有共同阶梯**。阶梯见 docs/design-tokens.md 的「间距」一节。
///
/// 这里用**只减不增**的额度表：把当前违规数钉住，谁新增非阶梯值就失败；
/// 迁移一处就把额度降一。间距要逐页视觉验收，不必也不该一次改完。
const Set<int> _allowed = {0, 2, 4, 6, 8, 10, 12, 16, 20, 24, 32, 40, 48, 64};

/// 当前基线（UI 层不在阶梯上的间距值数量）。只允许减小。
const int _baseline = 3; // 设计规格例外：头像 40 占位的 1px 补偿 + 对话框 11:9 的两侧 36px 内边距

void main() {
  final sizedBoxGap = RegExp(r'SizedBox\(\s*(?:height|width):\s*(\d+(?:\.\d+)?)');
  final edgeInsets = RegExp(r'EdgeInsets\.(?:all|symmetric|fromLTRB|only)\(([^)]*)\)');
  final number = RegExp(r'\d+(?:\.\d+)?');

  List<File> uiFiles() => [
    ...Directory('lib/src/features').listSync(recursive: true),
    ...Directory('lib/src/app').listSync(recursive: true),
  ].whereType<File>().where((f) => f.path.endsWith('.dart')).toList();

  test('间距值落在 4 基阶梯上（额度只减不增）', () {
    final offenders = <String>[];
    for (final file in uiFiles()) {
      final rel = file.path.replaceAll(r'\', '/');
      final lines = file.readAsLinesSync();
      for (final (i, line) in lines.indexed) {
        if (line.trimLeft().startsWith('//')) continue;
        final values = <double>[];
        final sm = sizedBoxGap.firstMatch(line);
        // 带 child 的 SizedBox 是尺寸容器（图标、占位），不是间隔。
        if (sm != null && !line.contains('child:')) {
          values.add(double.parse(sm.group(1)!));
        }
        final em = edgeInsets.firstMatch(line);
        // 括号里含三元/表达式时跳过，避免把 `x - 1` 里的数字当成间距。
        if (em != null && !em.group(1)!.contains('?')) {
          for (final n in number.allMatches(em.group(1)!)) {
            values.add(double.parse(n.group(0)!));
          }
        }
        for (final v in values) {
          if (v < 0 || v > 64) continue;
          if (_allowed.contains(v.toInt())) continue;
          offenders.add('$rel:${i + 1}: ${line.trim()}');
        }
      }
    }
    expect(
      offenders.length,
      lessThanOrEqualTo(_baseline),
      reason:
          '新增了不在间距阶梯上的值（阶梯见 docs/design-tokens.md）：\n'
          '${offenders.take(20).join('\n')}',
    );
  });

  test('正则识别裸数字，不误伤令牌与尺寸容器', () {
    expect(sizedBoxGap.hasMatch('const SizedBox(height: 14)'), isTrue);
    expect(sizedBoxGap.hasMatch('SizedBox(width: AppResponsive.gutter)'), isFalse);
    expect(edgeInsets.hasMatch('EdgeInsets.fromLTRB(16, 12, 16, 0)'), isTrue);
  });
}