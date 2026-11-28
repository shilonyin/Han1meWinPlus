// 回归：阅读器必须认得 Windows 绝对路径。
//
// 实测故障：整本缓存解压出来的是 `C:\...\1.image`，阅读器只把
// `url.startsWith('/')` 当本地文件，Windows 盘符路径被当成网络地址交给
// CachedNetworkImageProvider，两页一起渲染成破图占位。
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/platform_paths.dart';

void main() {
  group('isLocalFilePath', () {
    test('认得 Windows 盘符、Unix 绝对路径与 file://', () {
      expect(isLocalFilePath(r'C:\Users\someone\Temp\comic\1.image'), isTrue);
      expect(isLocalFilePath(r'D:/comic/1.jpg'), isTrue);
      expect(isLocalFilePath('/home/someone/1.jpg'), isTrue);
      expect(isLocalFilePath('file:///C:/comic/1.jpg'), isTrue);
    });

    test('不把网络地址当本地文件', () {
      expect(isLocalFilePath('https://storage-b.picacomic.com/a.jpg'), isFalse);
      expect(isLocalFilePath('http://127.0.0.1/a.jpg'), isFalse);
      expect(isLocalFilePath(''), isFalse);
      // 相对路径既不是本地绝对文件也不是可用 URL，按网络侧处理（原行为）。
      expect(isLocalFilePath('comic/1.jpg'), isFalse);
    });

    test('localPathOf 去掉 file:// 前缀，其余原样', () {
      expect(localPathOf(r'C:\a\1.jpg'), r'C:\a\1.jpg');
      // toFilePath 会按平台换分隔符（Windows 上是反斜杠），这里只校验
      // 「协议被剥掉、指向同一个文件」，不锁死某一种分隔符。
      final converted = localPathOf('file:///C:/a/1.jpg');
      expect(converted.startsWith('file://'), isFalse);
      // Windows 上 toFilePath 返回反斜杠，统一成 / 再比。
      expect(converted.replaceAll('\\', '/'), 'C:/a/1.jpg');
    });
  });
}
