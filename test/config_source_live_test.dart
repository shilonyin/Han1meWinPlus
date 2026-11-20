import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/local/comic_source_store.dart';
import 'package:han1me_win_plus/src/data/remote/web_comic_source_api.dart';

/// 真实网络抓取验证：只在显式设置 RUN_LIVE_SOURCE_TEST=1 时跑。
///
/// 平时的 CI 不该依赖外网，所以默认 skip；本机排查「导入的源到底能不能用」
/// 时用 `RUN_LIVE_SOURCE_TEST=1 flutter test test/config_source_live_test.dart`。
void main() {
  final enabled = Platform.environment['RUN_LIVE_SOURCE_TEST'] == '1';

  test('抓取追更漫画的列表页并解析出条目', () async {
    final home = Platform.environment['USERPROFILE'] ?? '';
    final file = File('$home\\Desktop\\cmbok-sources.json');
    expect(file.existsSync(), isTrue, reason: '先导出 cmbok-sources.json 到桌面');

    final sources =
        ComicSourceStore.parseSourcesJson(file.readAsStringSync());
    final source = sources.firstWhere((s) => s.name == '追更漫画');

    final items = await WebComicSourceApi().fetchList(source);
    expect(items.length, greaterThan(10));
    expect(items.first.title, isNotEmpty);
    expect(items.first.coverUrl, startsWith('http'));
    expect(items.first.id, startsWith('http'));
  }, skip: enabled ? false : '设置 RUN_LIVE_SOURCE_TEST=1 才跑真实网络测试');

  test('抓取包子漫画的分类列表（多占位符 category_url）', () async {
    final home = Platform.environment['USERPROFILE'] ?? '';
    final file = File('$home\\Desktop\\cmbok-sources-v2.json');
    if (!file.existsSync()) return;
    final sources = ComicSourceStore.parseSourcesJson(file.readAsStringSync());
    final source = sources.firstWhere((s) => s.name.contains('包子'));

    // 先确认配置里有 categories（多占位符要靠它填默认值）。
    expect(source.categories, isNotEmpty);
    final items = await WebComicSourceApi().fetchList(source);
    expect(items.length, greaterThan(5), reason: '分类页应该能抓到多本漫画');
    expect(items.first.title, isNotEmpty);
    expect(items.first.id, startsWith('http'));
  }, skip: enabled ? false : '设置 RUN_LIVE_SOURCE_TEST=1 才跑真实网络测试');
}
