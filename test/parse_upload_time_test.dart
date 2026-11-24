import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/features/search/yume_schedule_view.dart';

void _expectDuration(String input, Duration expected) {
  final parsed = parseUploadTime(input);
  expect(parsed, isNotNull, reason: input);
  final elapsed = DateTime.now().difference(parsed!).abs();
  expect(
    (elapsed - expected).abs().inSeconds,
    lessThan(3),
    reason: '$input 应解析为 $expected 前',
  );
}

void main() {
  test('parseUploadTime 解析常见相对时间', () {
    _expectDuration('23小时前', const Duration(hours: 23));
    _expectDuration('3天前', const Duration(days: 3));
    _expectDuration('2週前', const Duration(days: 14));
    _expectDuration('2周前', const Duration(days: 14));
    _expectDuration('1個月前', const Duration(days: 30));
    _expectDuration('昨天', const Duration(days: 1));
    _expectDuration('5分钟前', const Duration(minutes: 5));
  });

  test('parseUploadTime 接受空格、放送后缀和刚刚', () {
    _expectDuration('2 週前', const Duration(days: 14));
    _expectDuration('23 小时前放送', const Duration(hours: 23));
    _expectDuration('3 天前', const Duration(days: 3));
    _expectDuration('刚刚', Duration.zero);
  });

  test('parseUploadTime 对空值和未知文本返回 null', () {
    expect(parseUploadTime(null), isNull);
    expect(parseUploadTime(''), isNull);
    expect(parseUploadTime('明年'), isNull);
  });
}
