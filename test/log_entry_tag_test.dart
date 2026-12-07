// 回归：日志条目的 tag 必须是独立一列，不能拼进正文开头。
//
// 背景（用户反馈原话）：「日志内容全都挤到一块了」。
// 原来 `RecentLogEntry.text` 把 tag 拼成 `[tag] message` 前缀，界面上 tag 占着
// 正文开头、和正文之间没有边界，扫一眼分不出哪部分是模块名、哪部分是正文。
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/app_logger.dart';

void main() {
  group('RecentLogEntry 的 tag 独立成字段', () {
    test('tag 不再拼进 text', () {
      final entry = RecentLogEntry(
        time: DateTime(2026, 12, 8),
        level: LogLevel.info,
        tag: 'doc',
        text: 'dart=605ms [video] https://hanime1.me/watch?v=1',
      );
      expect(entry.tag, 'doc');
      expect(entry.text, isNot(startsWith('[')), reason: 'tag 不该出现在正文开头');
      expect(entry.text, isNot(contains('[doc]')), reason: 'tag 不该混在正文里');
    });

    test('没有 tag 时是空串而不是 null', () {
      final entry = RecentLogEntry(
        time: DateTime(2026, 12, 8),
        level: LogLevel.debug,
        tag: '',
        text: '早期日志没有模块名',
      );
      expect(entry.tag, isEmpty);
    });

    test('timeLabel 仍是到秒的两位数格式', () {
      final entry = RecentLogEntry(
        time: DateTime(2026, 12, 8, 9, 5, 3),
        level: LogLevel.info,
        tag: 'startup',
        text: 'x',
      );
      expect(entry.timeLabel, '09:05:03');
    });
  });
}
