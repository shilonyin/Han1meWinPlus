import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/features/comics/comic_source_manager.dart';

void main() {
  test('远程漫画源只接受有效的 HTTPS 地址', () {
    expect(
      ComicSourceTrust.validate('https://example.com/source.js').host,
      'example.com',
    );
    expect(
      () => ComicSourceTrust.validate('http://example.com/source.js'),
      throwsA(isA<StateError>()),
    );
    expect(
      () => ComicSourceTrust.validate('not a url'),
      throwsA(isA<StateError>()),
    );
  });

  test('漫画脚本摘要使用内容 SHA-256', () {
    expect(
      ComicSourceTrust.digest('hello'),
      '2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824',
    );
  });

  test('没有确认回调时失败关闭，确认结果由调用方决定', () async {
    const update = ComicSourceUpdate(
      key: 'demo',
      url: 'https://example.com/source.js',
      sha256: 'abc123',
    );

    expect(await ComicSourceTrust.confirm(update, null), isFalse);
    expect(await ComicSourceTrust.confirm(update, (_) async => true), isTrue);
    expect(await ComicSourceTrust.confirm(update, (_) async => false), isFalse);
  });
}
