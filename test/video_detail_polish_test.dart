import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show RenderParagraph, RenderRepaintBoundary;
import 'package:han1me_win_plus/src/features/video/player_overlay_surface.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';
import 'package:han1me_win_plus/src/features/video/video_player_controls.dart';
import 'package:han1me_win_plus/src/features/video/video_controller.dart';
import 'package:han1me_win_plus/src/features/video/player_settings_sheet.dart';
import 'package:han1me_win_plus/src/features/video/player_menu_style.dart';
import 'package:han1me_win_plus/src/features/video/video_comments.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/color_contrast.dart';
import 'package:han1me_win_plus/src/core/developer_mode.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/core/configured_media_kit_video_player.dart';
import 'package:han1me_win_plus/src/data/local/library_repository.dart';
import 'package:han1me_win_plus/src/domain/models/account.dart';
import 'package:han1me_win_plus/src/domain/models/video.dart';
import 'package:han1me_win_plus/src/domain/models/video_title.dart';
import 'package:han1me_win_plus/src/features/account/account_controller.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';
import 'package:han1me_win_plus/src/features/video/comments_controller.dart';
import 'package:han1me_win_plus/src/features/video/video_detail_immersive.dart';

class _StubSettings extends SettingsController {
  _StubSettings(this._value);
  final AppSettings _value;

  @override
  Future<AppSettings> build() async => _value;
}

/// 书库替身：不读盘。
class _StubLibrary extends LibraryController {
  @override
  Future<LibraryState> build() async => const LibraryState();
}

/// 账号替身：build 永不完成，详情页因此按"未登录"渲染。
class _AccountStub extends AccountController {
  final _never = Completer<Account?>();

  @override
  Future<Account?> build() => _never.future;
}

class _Player {
  double playbackSpeed = 1;
  _Player get value => this;
  void setPlaybackSpeed(double v) => playbackSpeed = v;
}

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  Size size = const Size(1260, 790),
  double scale = 1,
  Widget? child,
  AppSettings settings = const AppSettings(commentsEnabled: true),
  ValueChanged<VideoCard>? select,
  VoidCallback? loadComments,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      libraryProvider.overrideWith(_StubLibrary.new),
      accountProvider.overrideWith(_AccountStub.new),
      settingsProvider.overrideWith(
        () => _StubSettings(settings),
      ),
      commentsProvider(
        '41',
      ).overrideWith((ref) async => const CommentPage(comments: [])),
      commentsProvider('8').overrideWith((ref) async {
        loadComments?.call();
        return const CommentPage(comments: []);
      }),
    ],
  );
  addTearDown(container.dispose);
  final video = VideoDetail(
    id: '8',
    title: '远行',
    coverUrl: '',
    sources: const [VideoSource(quality: '1080p', url: 'clip.mp4')],
    tags: [for (var i = 0; i < 10; i++) VideoTag(name: '标签 $i')],
    playlist: [
      for (var i = 1; i <= 50; i++)
        VideoCard(
          id: '$i',
          title: i == 8 ? '冬天的港口，一艘缓缓进港的船，这是一个很长很长的标题，测试文字换行是否正常' : '旅途 $i',
          coverUrl: '',
          duration: '25:10',
        ),
    ],
    description: '只在正文里出现一次。',
    artist: '作者名字',
    genre: '作者名字',
    duration: '25:10',
    commentCount: 0,
    related: const [],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: appTheme(null, const Color(0xff00534a)),
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, widget) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: widget!,
        ),
        home: Scaffold(
          body:
              child ??
              VideoDetailImmersiveView(
                video: video,
                onBack: () {},
                onEpisodeSelected: select,
              ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

void _expectPlayerSelection(
  WidgetTester tester,
  Finder selected,
  Finder other,
) {
  TextStyle style(Finder finder) =>
      tester.renderObject<RenderParagraph>(finder).text.style!;
  final highlight = playerSelectionColorOf(tester.element(selected));
  expect(style(selected).color, highlight);
  expect(style(selected).fontWeight, FontWeight.w700);
  expect(style(other).color, Colors.white);
  expect(style(other).fontWeight, isNot(FontWeight.w700));
  expect(find.byIcon(Symbols.check_rounded), findsNothing);
  for (final item in tester.widgetList<MenuItemButton>(
    find.byType(MenuItemButton),
  )) {
    expect(item.trailingIcon, isNull);
  }
  expect(
    find.ancestor(
      of: selected,
      matching: find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.selected == true,
      ),
    ),
    findsWidgets,
  );
}

void main() {
  test('单色播放器菜单的选中项在鼠标移开后仍有独立底色', () {
    final selected = playerMenuItemStyle(selectedColor: Colors.white);
    final normal = playerMenuItemStyle();
    for (final states in [<WidgetState>{}, {WidgetState.disabled}]) {
      final fill = selected.backgroundColor?.resolve(states);
      expect(fill?.a ?? 0, greaterThan(0));
      expect(fill, isNot(normal.backgroundColor?.resolve(states)));
    }
  });

  test('标题只去除与列表序号相同的集号，不吞掉倒序集号和无副标题的集数', () {
    expect(episodeTitleAfterNumber('第 02 集　冬天', 2), '冬天');
    expect(episodeTitleAfterNumber('第 12 話：冬天', 1), '第 12 話：冬天');
    expect(episodeTitleAfterNumber('第 2 集', 2), '第 2 集');
    expect(episodeTitleAfterNumber('特别篇', 2), '特别篇');
  });

  setUp(() {
    final old = developerMode.value;
    developerMode.value = true;
    addTearDown(() => developerMode.value = old);
  });
  testWidgets('简介只排一次，进入评论后才读取内容并启用评论入口', (tester) async {
    var reads = 0;
    final c = await _pump(tester, loadComments: () => reads++);
    final sub = c.listen(videoTabProvider('8'), (_, __) {});
    addTearDown(sub.close);
    expect(find.text('只在正文里出现一次。'), findsOneWidget);
    expect(find.byType(VideoCommentSlivers), findsNothing);
    expect(reads, 0);
    await _tap(tester, find.text('评论'));
    expect(reads, 1);
    expect(find.byType(VideoCommentSlivers), findsOneWidget);
    expect(sub.read(), 1);
    await _tap(tester, find.byIcon(Symbols.sort_rounded));
    expect(find.byType(MenuItemButton), findsWidgets);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await _tap(tester, find.text('概览'));
    expect(sub.read(), 0);
  });

  testWidgets('筛选后原集号和选中对象保持一致，返回剧集列表保留搜索条件', (tester) async {
    VideoCard? picked;
    await _pump(tester, select: (item) => picked = item);
    await _tap(tester, find.text('剧集列表'));
    await tester.enterText(find.byType(TextField), '冬天');
    await tester.pumpAndSettle();
    expect(find.text('08'), findsOneWidget);
    expect(find.text('01'), findsNothing);
    await _tap(tester, find.byTooltip('列表视图'));
    await _tap(tester, find.text('08'));
    expect(picked?.id, '8');
    await _tap(tester, find.text('概览'));
    await _tap(tester, find.text('剧集列表'));
    expect(find.text('冬天'), findsOneWidget);
    await _tap(tester, find.byTooltip('清除'));
    expect(find.text('01'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('评论选集可以搜索并取消，按原序号选择目标', (tester) async {
    final c = await _pump(tester);
    await _tap(tester, find.text('评论'));
    await _tap(tester, find.byIcon(Symbols.switch_video_rounded));
    await tester.enterText(find.byType(TextField), '旅途 41');
    await tester.pumpAndSettle();
    expect(find.text('41'), findsOneWidget);
    await _tap(tester, find.byTooltip('关闭'));
    expect(c.read(selectedCommentVideoIdProvider('8')), '8');
    await _tap(tester, find.byIcon(Symbols.switch_video_rounded));
    await tester.enterText(find.byType(TextField), '旅途 41');
    await tester.pumpAndSettle();
    await _tap(tester, find.text('41'));
    expect(c.read(selectedCommentVideoIdProvider('8')), '41');
  });
  testWidgets('磨砂浮层透出画面颜色，柔化明暗交界，纯白画面上的文字保持对比度', (tester) async {
    final key = GlobalKey();
    await _pump(
      tester,
      child: Center(
        child: RepaintBoundary(
          key: key,
          child: const SizedBox(
            width: 320,
            height: 100,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: ColoredBox(color: Colors.black)),
                    Expanded(child: ColoredBox(color: Colors.white)),
                  ],
                ),
                PlayerOverlaySurface(dense: true, child: SizedBox.expand()),
              ],
            ),
          ),
        ),
      ),
    );
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final accent = playerSelectionColorOf(key.currentContext!);
    await tester.runAsync(() async {
      final image = await boundary.toImage();
      try {
        final bytes = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        Color pixel(int x) {
          final offset = (20 * image.width + x) * 4;
          return Color.fromARGB(
            255,
            bytes.getUint8(offset),
            bytes.getUint8(offset + 1),
            bytes.getUint8(offset + 2),
          );
        }

        final dark = pixel(40);
        final light = pixel(280);
        expect(light.r - dark.r, greaterThan(.15));
        expect(pixel(155).r, greaterThan(dark.r));
        expect(pixel(165).r, lessThan(light.r));
        expect(
          contrastRatio(Colors.white, light),
          greaterThanOrEqualTo(accessibleTextMinContrast),
        );
        expect(
          contrastRatio(accent, light),
          greaterThanOrEqualTo(accessibleTextMinContrast),
        );
      } finally {
        image.dispose();
      }
    });
  });

  testWidgets('播放浮层有明确的当前项，Esc 关闭，点击切换', (tester) async {
    var picked = 0;
    await _pump(
      tester,
      child: Center(
        child: MenuAnchor(
          style: playerMenuPanelStyle(),
          builder: (context, menu, _) =>
              TextButton(onPressed: menu.open, child: const Text('画质')),
          menuChildren: playerMenuPanel([
            for (final q in [1080, 720])
              playerMenuItem(
                selected: q == 1080,
                onPressed: () => picked = q,
                child: Text('${q}p'),
              ),
          ]),
        ),
      ),
    );
    await _tap(tester, find.text('画质'));
    _expectPlayerSelection(tester, find.text('1080p'), find.text('720p'));
    expect(find.byType(BackdropFilter), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('720p'), findsNothing);
    await _tap(tester, find.text('画质'));
    await _tap(tester, find.text('720p'));
    expect(picked, 720);
    expect(find.text('1080p'), findsNothing);
  });

  testWidgets('播放设置的倍速即时生效，长面板保留关闭按钮', (tester) async {
    final player = _Player();
    await _pump(
      tester,
      child: Center(
        child: SizedBox(
          width: 390,
          height: 450,
          child: PlayerSettingsSheet(controller: player),
        ),
      ),
    );
    await _tap(tester, find.text('1.25×'));
    expect(player.playbackSpeed, 1.25);
    _expectPlayerSelection(tester, find.text('1.25×'), find.text('1×'));
    expect(find.byTooltip('关闭'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final size in [
    const Size(1280, 720),
    const Size(900, 460),
    const Size(480, 270),
    const Size(380, 240),
  ]) {
    testWidgets('播放器底栏贴边可操作，设置从右侧滑入 $size', (tester) async {
      final player = VideoPlayerController.networkUrl(
        Uri.parse('https://example.invalid/clip.mp4'),
      );
      final quality = ValueNotifier<String?>('1080p');
      addTearDown(player.dispose);
      addTearDown(quality.dispose);
      await _pump(
        tester,
        size: size,
        child: Stack(
          children: [
            VideoPlayerControls(
              controller: player,
              quality: quality,
              fullscreen: false,
              video: const VideoDetail(
                id: 'v',
                title: '窗口',
                tags: [],
                sources: [],
                playlist: [],
                related: [],
              ),
              onFullscreen: () async {},
              onInteraction: () {},
              onQualitySelected: (_) {},
              onSuperResolutionSelected: (_) {},
              onPrevious: () {},
              onNext: () {},
              onFloat: () {},
            ),
          ],
        ),
      );
      final bar = find.byType(VideoPlayerControls);
      expect(tester.getBottomLeft(bar), Offset(0, size.height));
      expect(tester.getSize(bar).width, size.width);
      expect(
        find.descendant(of: bar, matching: find.byType(BackdropFilter)),
        findsNothing,
      );
      expect(
        find.byIcon(Symbols.picture_in_picture_rounded).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byIcon(Symbols.fullscreen_rounded).hitTestable(),
        findsOneWidget,
      );
      await tester.tap(find.byIcon(Symbols.settings_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      final sheet = find.byType(PlayerSettingsSheet);
      final startX = tester.getTopLeft(sheet).dx;
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(sheet).dx, lessThan(startX));
      for (final tile in tester.widgetList<SwitchListTile>(
        find.descendant(of: sheet, matching: find.byType(SwitchListTile)),
      )) {
        expect(tile.hoverColor, Colors.transparent);
      }
      if (size.height >= 460) {
        final scroll = find.descendant(
          of: sheet,
          matching: find.byType(Scrollable),
        );
        expect(
          tester.state<ScrollableState>(scroll.first).position.maxScrollExtent,
          0,
        );
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  test('超分状态按播放器隔离，失败、嵌入和旧请求均不能误报开启', () async {
    final first = PlayerSuperResolution();
    final other = PlayerSuperResolution();
    addTearDown(first.dispose);
    addTearDown(other.dispose);
    const config = AppSettings(superResolutionMode: SuperResolutionMode.quality);
    await first.apply(config, (_) async => true);
    await other.apply(config, (_) async => false);
    expect(other.value, SuperResolutionMode.off);
    expect(first.value, SuperResolutionMode.quality);
    var sent = false;
    await first.apply(config.copyWith(videoRenderer: VideoRenderer.mediacodecEmbed),
        (_) async => sent = true);
    expect(sent, isFalse);
    expect(first.value, SuperResolutionMode.off);

    final started = Completer<void>();
    final release = Completer<bool>();
    final changes = <SuperResolutionMode>[];
    first.addListener(() => changes.add(first.value));
    final stale = first.apply(config, (_) {
      started.complete();
      return release.future;
    });
    await started.future;
    final latest = first.apply(config.copyWith(superResolutionMode: SuperResolutionMode.natural),
        (_) async => true);
    release.complete(true);
    await Future.wait([stale, latest]);
    expect(changes, [SuperResolutionMode.natural]);
    await first.apply(config, (_) async => false);
    expect(first.value, SuperResolutionMode.off);
  });

  test('播放器释放后忽略迟到的超分下发结果', () async {
    final resolution = PlayerSuperResolution();
    final ready = Completer<void>();
    final finish = Completer<bool>();
    final request = resolution.apply(
      const AppSettings(superResolutionMode: SuperResolutionMode.efficiency),
      (_) {
        ready.complete();
        return finish.future;
      },
    );
    await ready.future;
    resolution.dispose();
    finish.complete(true);
    await request;
    expect(resolution.value, SuperResolutionMode.off);
  });

  for (final compact in [false, true]) {
    testWidgets('实际生效状态关闭时超分按钮不沿用开启设置，切源时刷新已打开的菜单 compact=$compact', (tester) async {
      final player = VideoPlayerController.networkUrl(Uri.parse('https://example.invalid/clip.mp4'));
      final quality = ValueNotifier<String?>('720p');
      final resolution = PlayerSuperResolution();
      addTearDown(player.dispose);
      addTearDown(quality.dispose);
      addTearDown(resolution.dispose);
      const config = AppSettings(superResolutionMode: SuperResolutionMode.quality);
      await resolution.apply(config, (_) async => true);
      expect(resolution.updateSourceSize(3840, 2160), isTrue);
      SuperResolutionMode? requested;
      await resolution.apply(config, (mode) async {
        requested = mode;
        return true;
      });
      expect(requested, SuperResolutionMode.off);
      await _pump(
        tester,
        size: compact ? const Size(560, 380) : const Size(1260, 790),
        settings: config,
        child: Stack(
          children: [
            VideoPlayerControls(
              controller: player,
              fullscreen: false,
              onFullscreen: () async {},
              onInteraction: () {},
              video: const VideoDetail(
                id: 'effective-state',
                title: '剧集',
                sources: [VideoSource(quality: '720p', url: 'a.mp4')],
                tags: [],
                playlist: [],
                related: [],
              ),
              quality: quality,
              superResolution: resolution,
              onQualitySelected: (_) {},
              onSuperResolutionSelected: (_) {},
            ),
          ],
        ),
      );
      final l10n = AppLocalizations.of(tester.element(find.byType(VideoPlayerControls)))!;
      final icon = find.byIcon(Symbols.auto_awesome_rounded);
      if (compact) {
        await _tap(tester, find.byIcon(Symbols.more_vert_rounded));
        await _tap(tester, find.text(l10n.superResolution));
      } else {
        expect(tester.widget<Icon>(icon).fill, 0);
        await _tap(tester, find.byTooltip(l10n.superResolution));
      }
      _expectPlayerSelection(tester, find.text(l10n.vpOff), find.text(l10n.vpSrQuality));
      expect(resolution.updateSourceSize(null, null), isFalse);
      expect(resolution.updateSourceSize(1280, 720), isTrue);
      await resolution.apply(config, (_) async => true);
      await tester.pumpAndSettle();
      _expectPlayerSelection(tester, find.text(l10n.vpSrQuality), find.text(l10n.vpOff));
      if (!compact) expect(tester.widget<Icon>(icon).fill, 1);
      expect(resolution.updateSourceSize(2160, 3840), isTrue);
      await resolution.apply(config, (_) async => true);
      await tester.pumpAndSettle();
      _expectPlayerSelection(tester, find.text(l10n.vpOff), find.text(l10n.vpSrQuality));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    });
  }

  testWidgets('实际播放控制条能连续打开画质、超分、选集和倍速菜单', (tester) async {
    final player = VideoPlayerController.networkUrl(
      Uri.parse('https://example.invalid/clip.mp4'),
    );
    final quality = ValueNotifier<String?>('1080p');
    addTearDown(player.dispose);
    addTearDown(quality.dispose);
    SuperResolutionMode? sr;
    String? episode;
    var next = 0;
    await _pump(
      tester,
      child: Stack(
        children: [
          VideoPlayerControls(
            controller: player,
            fullscreen: false,
            onFullscreen: () async {},
            onInteraction: () {},
            video: const VideoDetail(
              id: 'a',
              title: '剧集',
              sources: [
                VideoSource(quality: '1080p', url: 'a.mp4'),
                VideoSource(quality: '720p', url: 'b.mp4'),
              ],
              tags: [],
              playlist: [
                VideoCard(id: 'a', title: '开篇', coverUrl: ''),
                VideoCard(id: 'b', title: '第二天', coverUrl: ''),
              ],
              related: [],
            ),
            quality: quality,
            onQualitySelected: (source) => quality.value = source.quality,
            onSuperResolutionSelected: (mode) => sr = mode,
            onNext: () => next++,
            onEpisodeSelected: (item) => episode = item.id,
          ),
        ],
      ),
    );
    final l = AppLocalizations.of(
      tester.element(find.byType(VideoPlayerControls)),
    )!;
    await _tap(tester, find.text(l.vpNextEpisode));
    expect(next, 1);
    await _tap(tester, find.byIcon(Symbols.high_quality_rounded));
    final menu = find.byWidgetPredicate(
      (w) => w is PlayerOverlaySurface && w.dense,
    );
    final controls = find.byWidgetPredicate(
      (w) => w is PlayerOverlaySurface && !w.dense,
    );
    expect(
      tester.getBottomLeft(menu).dy,
      lessThan(tester.getTopLeft(controls).dy),
    );
    _expectPlayerSelection(
      tester,
      find.descendant(of: menu, matching: find.text('1080P')),
      find.text('720P'),
    );
    await _tap(tester, find.text('720P'));
    expect(quality.value, '720p');
    await _tap(tester, find.byTooltip(l.superResolution));
    _expectPlayerSelection(tester, find.text(l.vpOff), find.text(l.vpSrSmooth));
    await _tap(tester, find.text(l.vpSrSmooth));
    expect(sr, SuperResolutionMode.natural);
    await _tap(tester, find.byTooltip(l.episodeList));
    _expectPlayerSelection(
      tester,
      find.textContaining('开篇'),
      find.textContaining('第二天'),
    );
    await _tap(tester, find.textContaining('第二天'));
    expect(episode, 'b');
    await _tap(tester, find.byTooltip(l.playbackSpeed));
    expect(find.text('1.5×'), findsOneWidget);
    _expectPlayerSelection(tester, find.text('1×'), find.text('1.5×'));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('1.5×'), findsNothing);
    await _tap(tester, find.byTooltip(l.psTitle));
    expect(
      tester.getBottomLeft(find.byType(PlayerSettingsSheet)).dy,
      lessThan(tester.getTopLeft(controls).dy),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(560, 380);
    await tester.pumpAndSettle();
    await _tap(tester, find.byIcon(Symbols.more_vert_rounded));
    await _tap(tester, find.text(l.playbackSpeed));
    _expectPlayerSelection(tester, find.text('1×'), find.text('1.5×'));
    final speeds = find.ancestor(of: find.text('1×'), matching: menu).first;
    expect(
      tester.getBottomLeft(speeds).dy,
      lessThan(tester.getTopLeft(controls).dy),
    );
    await tester.ensureVisible(find.text('3×'));
    await tester.pumpAndSettle();
    expect(find.text('3×').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  for (final width in [460.0, 1080.0, 1600.0]) {
    testWidgets('长标题、多标签和大字号的概览与剧集布局 $width', (tester) async {
      await _pump(
        tester,
        size: Size(width, 900),
        scale: width == 1080 ? 1.4 : 2,
      );
      expect(tester.takeException(), isNull);
      await _tap(tester, find.text('剧集列表'));
      expect(tester.takeException(), isNull);
      await _tap(tester, find.byTooltip('列表视图'));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('播放右键菜单共用 PlayerOverlaySurface 磨砂质感，贴边自动翻转且支持选态高亮与 Esc 关闭', (
    tester,
  ) async {
    String? picked;
    late BuildContext hostContext;
    await _pump(
      tester,
      size: const Size(800, 500),
      child: Builder(
        builder: (context) {
          hostContext = context;
          return const ColoredBox(color: Colors.black);
        },
      ),
    );

    // 在右下角极近边缘处弹出，菜单应自动向左上翻转并保持在视口安全边距内。
    final firstCall = showPlayerContextMenu<String>(
      context: hostContext,
      globalPosition: const Offset(790, 490),
      entries: const [
        PlayerContextMenuItem(
          value: 'pause',
          icon: Symbols.pause_rounded,
          label: '暂停',
        ),
        PlayerContextMenuDivider(),
        PlayerContextMenuItem(
          value: 'stats',
          icon: Symbols.monitoring_rounded,
          label: '隐藏解码统计信息',
          shortcut: 'S',
          active: true,
        ),
      ],
    ).then((value) => picked = value);
    await tester.pumpAndSettle();

    final surfaceFinder = find.byKey(const Key('player_context_menu_surface'));
    expect(surfaceFinder, findsOneWidget);
    final surface = tester.widget<PlayerOverlaySurface>(surfaceFinder);
    expect(surface.dense, isTrue, reason: '与画质/倍速/设置面板保持同一档磨砂浓度');

    final rect = tester.getRect(surfaceFinder);
    expect(rect.right, lessThanOrEqualTo(800 - 12));
    expect(rect.bottom, lessThanOrEqualTo(500 - 12));
    expect(rect.left, greaterThanOrEqualTo(12));
    expect(rect.top, greaterThanOrEqualTo(12));

    // 激活态菜单项应使用实心图标与选中高光色。
    final activeIcon = tester.widget<Icon>(
      find.byIcon(Symbols.monitoring_rounded),
    );
    expect(activeIcon.fill, 1);

    await _tap(tester, find.text('隐藏解码统计信息'));
    await firstCall;
    expect(picked, 'stats');

    // 再次弹出并按 Esc 关闭应返回 null。
    picked = 'untouched';
    final secondCall = showPlayerContextMenu<String>(
      context: hostContext,
      globalPosition: const Offset(120, 120),
      entries: const [
        PlayerContextMenuItem(
          value: 'play',
          icon: Symbols.play_arrow_rounded,
          label: '播放',
        ),
      ],
    ).then((value) => picked = value);
    await tester.pumpAndSettle();
    expect(surfaceFinder, findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await secondCall;
    expect(picked, isNull);
    expect(surfaceFinder, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('概览页签简介与基本信息紧贴页签条下方，不被保底最小高度垂直居中压出大空白', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pump(tester);
    final tabBottom = tester.getBottomLeft(find.byType(TabBar)).dy;
    final infoTop = tester.getTopLeft(find.text('基本信息')).dy;
    expect(
      infoTop - tabBottom,
      lessThan(60),
      reason: '概览内容应顶对齐在页签条下方约 24px 处，不应垂直居中空出一大片白',
    );
  });
}
