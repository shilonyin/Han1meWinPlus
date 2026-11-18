import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/settings.dart';

void main() {
  test('旧配置没有 dialogueEnhance 时默认关闭', () {
    final settings = AppSettings.fromJson(const <String, dynamic>{});
    expect(settings.dialogueEnhance, isFalse);
  });

  test('对白增强开关能写入、序列化并读回', () {
    final original = AppSettings.fromJson(const <String, dynamic>{});
    final updated = original.copyWith(dialogueEnhance: true);
    expect(updated.dialogueEnhance, isTrue);
    expect(updated.toJson()['dialogueEnhance'], isTrue);
    expect(AppSettings.fromJson(updated.toJson()).dialogueEnhance, isTrue);
  });
}
