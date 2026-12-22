import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/core/request_priority.dart';
import 'package:han1me_win_plus/src/data/han1me_repository.dart';
import 'package:han1me_win_plus/src/data/local/json_store.dart';
import 'package:han1me_win_plus/src/data/local/video_meta_cache.dart';
import 'package:han1me_win_plus/src/data/remote/webview_page_fetcher.dart';
import 'package:han1me_win_plus/src/domain/models/video.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';
import 'package:han1me_win_plus/src/features/shared/hover_preview.dart';
import 'package:han1me_win_plus/src/features/shared/video_card.dart';
import 'package:han1me_win_plus/src/features/shared/scroll_actions.dart';
import 'package:han1me_win_plus/src/features/video/play_window.dart';

/// 1x1 的透明 PNG。卡片封面在测试里不需要真图，给个能解码的最小图就够了——
/// 不给的话会走 CachedNetworkImage，测试进程里没有网络也没有缓存目录。
final MemoryImage _cover = MemoryImage(
  base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGA'
    'hKmMIQAAAABJRU5ErkJggg==',
  ),
);

VideoCard _video(String id) => VideoCard(
  id: id,
  title: '测试视频标题',
  coverUrl: 'https://example.invalid/cover.jpg',
  artist: '测试作者',
  rating: '99%',
  uploadTime: '3-5',
);

/// 带封面角标的卡片（时长 + 播放量）。角标只在字段有值时才画。
VideoCard _badgeVideo(String id) => VideoCard(
  id: id,
  title: '测试视频标题',
  coverUrl: 'https://example.invalid/cover.jpg',
  duration: '12:34',
  views: '1.2萬次',
);

/// 假仓库：卡片悬停会触发悬停预览去抓详情，测试里不能真发网络请求
/// （测试环境下 HttpClient 一律返回 400，会以未捕获异常的形式把测试打红）。
class _FakeRepository implements Han1meRepository {
  @override
  Future<VideoDetail> video(
    String baseUrl,
    String id, {
    bool preview = false,
    RequestPriority priority = RequestPriority.normal,
  }) async => VideoDetail(
    id: id,
    title: '测试视频',
    sources: const [
      VideoSource(quality: '720p', url: 'https://example.invalid/v.mp4'),
    ],
    tags: const [],
    playlist: const [],
    related: const [],
  );

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName} 不该被调用');
}

/// 假播放器：悬停预览在测试里不该碰真解码器（没有播放器插件）。
class _FakePreviewPlayer implements HoverPreviewPlayer {
  @override
  Future<void> start() async {}

  @override
  Future<void> dispose() async {}

  @override
  Widget buildSurface() => const SizedBox.shrink();
}

/// 固定返回一份设置的 SettingsController 替身（不读盘、不碰网络）。
class _StubSettings extends SettingsController {
  _StubSettings(this._value);
  final AppSettings _value;

  @override
  Future<AppSettings> build() async => _value;
}

Widget _tile(VideoCard video) => ProviderScope(
  overrides: [
    settingsProvider.overrideWith(() => _StubSettings(AppSettings())),
    han1meRepositoryProvider.overrideWithValue(_FakeRepository()),
  ],
  child: MaterialApp(
    theme: ThemeData(colorSchemeSeed: Colors.indigo),
    home: Scaffold(
      body: Center(
        // 高宽给足：横版卡是「16:9 封面 + 一行元信息」，盒子太小会报
        // RenderFlex 溢出，那是测试自己的问题，不是卡片的问题。
        child: SizedBox(
          width: 260,
          height: 300,
          child: VideoCardTile(
            video: video,
            horizontal: true,
            coverImage: _cover,
          ),
        ),
      ),
    ),
  ),
);

/// 卡片上会有两个 AnimatedScale：PressScale 的按下缩放与封面自己的悬停放大，
/// 所以这里看的是「集合里有没有 1.06」，而不是「唯一那个的 scale」。
Iterable<double> _scales(WidgetTester tester) => tester
    .widgetList<AnimatedScale>(find.byType(AnimatedScale))
    .map((widget) => widget.scale);

class _MemoryStore extends JsonStore {
  @override
  Future<Map<String, dynamic>> read(String fileName) async => {};

  @override
  Future<void> write(String fileName, Map<String, dynamic> value) async {}
}

class _ColdRepository extends _FakeRepository {
  final warmed = StreamController<void>.broadcast();
  int calls = 0;

  @override
  Future<VideoDetail> video(String baseUrl, String id, {bool preview = false, RequestPriority priority = RequestPriority.normal}) async {
    if (++calls == 1) throw WebViewPrefetchDeferred(warmed.stream);
    return super.video(baseUrl, id, priority: priority);
  }
}

void main() {
  test('可见卡片在站点就绪后自动补全一次', () async {
    final repo = _ColdRepository();
    final container = ProviderContainer(overrides: [
      settingsProvider.overrideWith(() => _StubSettings(const AppSettings())),
      han1meRepositoryProvider.overrideWithValue(repo),
      videoMetaCacheProvider.overrideWithValue(VideoMetaCache(_MemoryStore())),
    ]);
    addTearDown(container.dispose);
    addTearDown(repo.warmed.close);
    final meta = videoCardMetaProvider('retry');
    container.listen(meta, (_, __) {});
    await expectLater(container.read(meta.future), throwsA(isA<WebViewPrefetchDeferred>()));
    repo.warmed.add(null);
    await container.pump();
    expect((await container.read(meta.future)).title, '测试视频');
    expect(repo.calls, 2);
  });

  final realFactory = hoverPreviewPlayerFactory;
  setUp(() {
    // 悬停预览的播放器工厂是可变全局（见 hover_preview.dart 的说明），
    // 这里换成假实现，免得测试进程去起真解码器。
    hoverPreviewPlayerFactory = (source, headers) => _FakePreviewPlayer();
  });
  tearDown(() => hoverPreviewPlayerFactory = realFactory);

  test('点开过的 id 记进 openedVideoIdsProvider，重复点不重复记', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(container.read(openedVideoIdsProvider), isEmpty);
    container.read(openedVideoIdsProvider.notifier).mark('a');
    container.read(openedVideoIdsProvider.notifier).mark('a');
    container.read(openedVideoIdsProvider.notifier).mark('b');

    expect(container.read(openedVideoIdsProvider), {'a', 'b'});
  });

  testWidgets('鼠标移到卡片上时封面放大，移开后还原', (tester) async {
    await tester.pumpWidget(_tile(_video('v1')));
    await tester.pumpAndSettle();
    expect(_scales(tester), isNot(contains(1.06)));

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);

    // 悬停放大挂在封面上，不是整张卡：得把光标放到封面上，放到下面
    // 的文字区（卡片中心就在那儿）是不会放大的。
    final card = tester.getRect(find.byType(VideoCardTile));
    await mouse.moveTo(Offset(card.center.dx, card.top + 40));
    await tester.pumpAndSettle();
    expect(_scales(tester), contains(1.06));

    // 移出卡片（左上角在卡片外）。
    await mouse.moveTo(const Offset(2, 2));
    await tester.pumpAndSettle();
    expect(_scales(tester), isNot(contains(1.06)));
  });

  testWidgets('鼠标移到封面上时角标淡出，移开后回来', (tester) async {
    await tester.pumpWidget(_tile(_badgeVideo('v9')));
    await tester.pumpAndSettle();

    // 只看卡片内部：外层框架（Tooltip / InkWell 之类）也可能有 AnimatedOpacity。
    List<double> badgeOpacities() => tester
        .widgetList<AnimatedOpacity>(
          find.descendant(
            of: find.byType(VideoCardTile),
            matching: find.byType(AnimatedOpacity),
          ),
        )
        .map((widget) => widget.opacity)
        .toList();

    // 时长 + 播放量两个角标都在，且都是不透明的。
    expect(badgeOpacities(), [1.0, 1.0]);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);

    final card = tester.getRect(find.byType(VideoCardTile));
    await mouse.moveTo(Offset(card.center.dx, card.top + 40));
    await tester.pumpAndSettle();
    // 悬停时淡出：封面被推近、停稳 1.5 秒后还会在里面放预览画面，角标压在上面会挡住。
    expect(badgeOpacities(), [0.0, 0.0]);

    await mouse.moveTo(const Offset(2, 2));
    await tester.pumpAndSettle();
    expect(badgeOpacities(), [1.0, 1.0]);
  });

  testWidgets('网格底部内边距默认 24，浮着右下角操作时可以加大', (tester) async {
    Future<void> pumpGrid(double bottomPadding) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsProvider.overrideWith(() => _StubSettings(AppSettings())),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: VideoCardGrid(
                videos: [_video('g1'), _video('g2')],
                cardsPerRow: 2,
                horizontal: true,
                bottomPadding: bottomPadding,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    EdgeInsets gridPadding() =>
        tester.widget<GridView>(find.byType(GridView)).padding! as EdgeInsets;

    await pumpGrid(24);
    expect(gridPadding().bottom, 24);

    // 搜索页那种浮着刷新 / 回到顶部的列表要传到 floatingActionsClearance。
    await pumpGrid(floatingActionsClearance);
    expect(gridPadding().bottom, floatingActionsClearance);
  });

  testWidgets('点开过的卡片标题染主题色', (tester) async {
    // 换成不真正拉进程的启动器：openVideo 会一路返回 true，不再 push 路由。
    final previous = launchExecutable;
    launchExecutable = (arguments) async => true;
    addTearDown(() => launchExecutable = previous);

    final video = _video('v7');
    await tester.pumpWidget(_tile(video));
    await tester.pumpAndSettle();

    Color? titleColor() =>
        tester.widget<Text>(find.text(video.title)).style?.color;

    final primary = Theme.of(
      tester.element(find.byType(VideoCardTile)),
    ).colorScheme.primary;

    // 还没点开过：标题是主题自己的行内色，不是主题色。
    expect(titleColor(), isNot(primary));

    await tester.tap(find.text(video.title));
    await tester.pumpAndSettle();

    expect(titleColor(), primary);
  });

  testWidgets('悬停预览切卡时只重建涉事卡片，其余卡片不触发 build', (tester) async {
    final previousGrace = hoverPreviewGrace;
    hoverPreviewGrace = Duration.zero;
    addTearDown(() => hoverPreviewGrace = previousGrace);

    final keyA = UniqueKey();
    final keyB = UniqueKey();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWith(() => _StubSettings(AppSettings())),
          han1meRepositoryProvider.overrideWithValue(_FakeRepository()),
          videoMetaCacheProvider.overrideWithValue(
            VideoMetaCache(_MemoryStore()),
          ),
        ],
        child: MaterialApp(
          theme: ThemeData(colorSchemeSeed: Colors.indigo),
          home: Scaffold(
            body: Row(
              children: [
                SizedBox(
                  width: 260,
                  height: 300,
                  child: VideoCardTile(
                    key: keyA,
                    video: _video('a'),
                    horizontal: true,
                    coverImage: _cover,
                  ),
                ),
                SizedBox(
                  width: 260,
                  height: 300,
                  child: VideoCardTile(
                    key: keyB,
                    video: _video('b'),
                    horizontal: true,
                    coverImage: _cover,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    LayoutBuilder layoutOf(Key key) => tester.widget<LayoutBuilder>(
      find.descendant(
        of: find.byKey(key),
        matching: find.byType(LayoutBuilder),
      ).first,
    );

    final container = ProviderScope.containerOf(
      tester.element(find.byKey(keyA)),
    );
    final layoutA0 = layoutOf(keyA);
    final layoutB0 = layoutOf(keyB);

    // 刚移入 A（尚未满 1.5s 延迟）：不提前进入 preparing 转圈，两张卡片均不触发多余重建。
    container.read(hoverPreviewProvider.notifier).hover('a');
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(identical(layoutOf(keyA), layoutA0), isTrue);
    expect(identical(layoutOf(keyB), layoutB0), isTrue);

    // 停稳满悬停延迟后进入 playing 态：仅 A 重建，B 依然保持原实例。
    await tester.pump(hoverPreviewDelay);
    await tester.pump();
    expect(container.read(hoverPreviewProvider).playingId, 'a');
    final layoutA2 = layoutOf(keyA);
    expect(identical(layoutA2, layoutA0), isFalse);
    expect(identical(layoutOf(keyB), layoutB0), isTrue);

    // 移开 A：A 重建回到空闲态，B 全程 0 次额外重建。
    container.read(hoverPreviewProvider.notifier).unhover('a');
    await tester.pump();
    await tester.pump();
    expect(identical(layoutOf(keyA), layoutA2), isFalse);
    expect(identical(layoutOf(keyB), layoutB0), isTrue);
  });

  testWidgets('标记已打开视频时只重建对应卡片，其余卡片不触发 build', (tester) async {
    final keyA = UniqueKey();
    final keyB = UniqueKey();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWith(() => _StubSettings(AppSettings())),
          han1meRepositoryProvider.overrideWithValue(_FakeRepository()),
          videoMetaCacheProvider.overrideWithValue(
            VideoMetaCache(_MemoryStore()),
          ),
        ],
        child: MaterialApp(
          theme: ThemeData(colorSchemeSeed: Colors.indigo),
          home: Scaffold(
            body: Row(
              children: [
                SizedBox(
                  width: 260,
                  height: 300,
                  child: VideoCardTile(
                    key: keyA,
                    video: _video('open-a'),
                    horizontal: true,
                    coverImage: _cover,
                  ),
                ),
                SizedBox(
                  width: 260,
                  height: 300,
                  child: VideoCardTile(
                    key: keyB,
                    video: _video('open-b'),
                    horizontal: true,
                    coverImage: _cover,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    LayoutBuilder layoutOf(Key key) => tester.widget<LayoutBuilder>(
      find.descendant(
        of: find.byKey(key),
        matching: find.byType(LayoutBuilder),
      ).first,
    );

    final container = ProviderScope.containerOf(
      tester.element(find.byKey(keyA)),
    );
    final layoutA0 = layoutOf(keyA);
    final layoutB0 = layoutOf(keyB);

    container.read(openedVideoIdsProvider.notifier).mark('open-a');
    await tester.pump();

    expect(identical(layoutOf(keyA), layoutA0), isFalse);
    expect(identical(layoutOf(keyB), layoutB0), isTrue);
  });
}
