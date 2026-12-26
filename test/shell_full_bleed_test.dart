// 回归测试：哪些页面铺满到窗口顶、哪些要让出导航高度。
//
// 之前按「分支号」判断，分支 0 下的所有子页面（我的、签到、预告…）都被当成首页，
// 不给导航条让位，内容顶到浮动的导航条底下被盖住。
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/features/navigation/app_shell.dart';

void main() {
  test('首页铺满，分支 0 的其它非 Hero 子页都要让位', () {
    expect(shellContentFullBleed(path: '/', branchIndex: 0, comicMode: false), isTrue, reason: '首页自带 hero，铺满');
    for (final path in ['/check-in', '/previews/2026-11', '/search']) {
      expect(shellContentFullBleed(path: path, branchIndex: 0, comicMode: false), isFalse, reason: '$path 要让出导航高度');
    }
  });

  test('阅读页、我的页与壳内三分类铺满，其它分支的页面让位', () {
    expect(shellContentFullBleed(path: '/reading', branchIndex: 4, comicMode: false), isTrue);
    expect(shellContentFullBleed(path: '/category/previews', branchIndex: 6, comicMode: false), isTrue);
    expect(shellContentFullBleed(path: '/category/hentai', branchIndex: 7, comicMode: false), isTrue);
    expect(shellContentFullBleed(path: '/category/short', branchIndex: 8, comicMode: false), isTrue);
    expect(shellContentFullBleed(path: '/mine', branchIndex: 9, comicMode: false), isTrue, reason: '我的页自带全宽 hero，铺满到顶');
    expect(shellContentFullBleed(path: '/library', branchIndex: 1, comicMode: false), isFalse);
    expect(shellContentFullBleed(path: '/cache', branchIndex: 2, comicMode: false), isFalse);
    expect(shellContentFullBleed(path: '/settings', branchIndex: 3, comicMode: false), isFalse);
    expect(shellContentFullBleed(path: '/check-in', branchIndex: 5, comicMode: false), isFalse);
  });

  test('漫画模式的四个根页各有自己的顶栏，一直让位', () {
    for (var index = 0; index < 4; index++) {
      expect(shellContentFullBleed(path: '/', branchIndex: index, comicMode: true), isFalse);
    }
  });

  test('路径未知时按让位处理，不会把内容顶到导航条下面', () {
    expect(shellContentFullBleed(path: null, branchIndex: 0, comicMode: false), isFalse);
  });
}
