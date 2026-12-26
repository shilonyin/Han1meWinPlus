import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/data/local/library_repository.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_api.dart';
import 'package:han1me_win_plus/src/domain/models/account.dart';
import 'package:han1me_win_plus/src/domain/models/video.dart';
import 'package:han1me_win_plus/src/features/account/account_controller.dart';
import 'package:han1me_win_plus/src/features/account/profile_ambient_backdrop.dart';
import 'package:han1me_win_plus/src/features/author/author_controller.dart';
import 'package:han1me_win_plus/src/features/author/author_page.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';
import 'package:han1me_win_plus/src/features/shared/app_image_cache.dart';
import 'package:han1me_win_plus/src/features/shared/hero_image_filter.dart';
import 'package:han1me_win_plus/src/features/shared/video_card.dart';

class _StubSettings extends SettingsController {
  @override
  Future<AppSettings> build() async => const AppSettings();
}

class _StubAccount extends AccountController {
  @override
  Future<Account?> build() async => null;
}

class _StubLibrary extends LibraryController {
  @override
  Future<LibraryState> build() async => const LibraryState();
}

class _StubAuthorVideos extends AuthorVideosController {
  _StubAuthorVideos(this.result);

  final AuthorVideos result;

  @override
  Future<AuthorVideos> build(AuthorRequest request) async => result;
}

/// 生成一张 RGBA 像素测试样本：
/// - [pillarRatio] 为 0 时整图布满高频自然纹理（模拟正常横版高清封面）；
/// - [pillarRatio] > 0 时左右两侧对称铺纯色或柔和低纹理柱子、中间铺高亮纹理（模拟柱边竖图封装）。
Uint8List _syntheticRgba({
  required int width,
  required int height,
  double pillarRatio = 0.0,
  bool blurredPillar = false,
}) {
  final out = Uint8List(width * height * 4);
  final leftCut = (width * pillarRatio).round();
  final rightCut = width - leftCut;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final idx = (y * width + x) * 4;
      final inPillar = pillarRatio > 0 && (x < leftCut || x >= rightCut);
      int r;
      int g;
      int b;
      if (inPillar) {
        if (blurredPillar) {
          // 柔和缓慢漂移的暗灰模糊柱，相邻像素差极小。
          final base = 36 + ((x * 8) ~/ width);
          r = base;
          g = base;
          b = base + 4;
        } else {
          // 纯黑柱边。
          r = 8;
          g = 8;
          b = 8;
        }
      } else {
        // 中间或全幅高频丰富画面。
        final wave = ((x * 17 + y * 11) % 90);
        r = 120 + wave;
        g = 110 + ((x * 23 + y * 7) % 100);
        b = 130 + ((x * 13 + y * 19) % 85);
      }
      out[idx] = r;
      out[idx + 1] = g;
      out[idx + 2] = b;
      out[idx + 3] = 255;
    }
  }
  return out;
}

Future<void> _pumpAuthorPage(
  WidgetTester tester, {
  required List<VideoCard> videos,
  required Map<String, String> detailHeroCovers,
  int seed = 0,
  Size viewport = const Size(1600, 900),
  Brightness brightness = Brightness.dark,
}) async {
  tester.view.physicalSize = viewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final authorVideos = AuthorVideos(
    items: videos,
    artistId: 'artist-77',
    profile: AuthorProfile(
      name: '测试作者',
      avatarUrl: '',
      artistId: 'artist-77',
      videoCount: videos.length,
      subscriberCount: 1280,
    ),
  );

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsProvider.overrideWith(_StubSettings.new),
        accountProvider.overrideWith(_StubAccount.new),
        libraryProvider.overrideWith(_StubLibrary.new),
        authorVideosProvider.overrideWith(() => _StubAuthorVideos(authorVideos)),
        authorCardProvider.overrideWith((ref, artist) async => null),
        authorProfileProvider.overrideWith((ref, id) async => null),
        videoHeroCoverProvider.overrideWith(
          (ref, id) async => detailHeroCovers[id] ?? '',
        ),
      ],
      child: MaterialApp(
        theme: appTheme(null, const Color(0xffb3265a), brightness: brightness),
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AuthorPage(artist: '测试作者', debugBannerSeed: seed),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  test('isHeroAspectEligible 过滤竖屏、方形与过小缩略图，仅放行横屏高清图', () {
    expect(isHeroAspectEligible(1280, 720), isTrue);
    expect(isHeroAspectEligible(800, 600), isTrue); // 4:3 = 1.33 >= 1.25
    expect(isHeroAspectEligible(600, 600), isFalse); // 1:1 方形拒绝
    expect(isHeroAspectEligible(720, 1080), isFalse); // 竖图拒绝
    expect(isHeroAspectEligible(320, 180), isFalse); // 过小糊图拒绝
    expect(isHeroAspectEligible(0, 720), isFalse);
  });

  test('hasPillarboxBars 识别纯黑柱边与高斯模糊柱边封装图，不误伤正常横屏画面', () {
    const w = 320;
    const h = 180;
    final cleanLandscape = _syntheticRgba(width: w, height: h, pillarRatio: 0);
    final blackBars = _syntheticRgba(width: w, height: h, pillarRatio: 0.22);
    final blurredBars = _syntheticRgba(
      width: w,
      height: h,
      pillarRatio: 0.22,
      blurredPillar: true,
    );

    expect(hasPillarboxBars(cleanLandscape, w, h), isFalse);
    expect(hasPillarboxBars(blackBars, w, h), isTrue);
    expect(hasPillarboxBars(blurredBars, w, h), isTrue);
  });

  testWidgets('作者页采用全宽顶通 Hero 频道样式，自动跳过竖屏详情图并顺延选用合格横屏详情图', (
    tester,
  ) async {
    final prevEvaluator = HeroImageEligibility.debugEvaluator;
    HeroImageEligibility.debugClearCache();
    HeroImageEligibility.debugEvaluator = (url) async =>
        !url.contains('portrait');
    addTearDown(() {
      HeroImageEligibility.debugEvaluator = prevEvaluator;
      HeroImageEligibility.debugClearCache();
    });

    const videos = [
      VideoCard(
        id: 'v1',
        title: '更新作品一',
        coverUrl: 'https://img.example.com/thumb1.jpg',
      ),
      VideoCard(
        id: 'v2',
        title: '更新作品二',
        coverUrl: 'https://img.example.com/thumb2.jpg',
      ),
      VideoCard(
        id: 'v3',
        title: '更新作品三',
        coverUrl: 'https://img.example.com/thumb3.jpg',
      ),
    ];

    // 刻意让 v1、v2 详情图为竖屏，v3 详情图为合格横屏高清图。
    await _pumpAuthorPage(
      tester,
      videos: videos,
      detailHeroCovers: const {
        'v1': 'https://img.example.com/detail-portrait-1.jpg',
        'v2': 'https://img.example.com/detail-portrait-2.jpg',
        'v3': 'https://img.example.com/detail-wide-3.jpg',
      },
      seed: 0,
    );
    // 多推两轮让顺延探测完成。
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 300));

    final backdropRect = tester.getRect(
      find.byKey(const Key('author_hero_backdrop')),
    );
    expect(backdropRect.left, 0, reason: '作者页 Hero 背景全宽贴左，无内部圆角边距');
    expect(backdropRect.top, 0, reason: '作者页 Hero 背景直达窗口顶边');
    expect(backdropRect.width, closeTo(1600, 1));

    final heroImage = tester.widget<AppCachedNetworkImage>(
      find.descendant(
        of: find.byKey(const Key('author_hero_backdrop')),
        matching: find.byType(AppCachedNetworkImage),
      ),
    );
    expect(
      heroImage.imageUrl,
      'https://img.example.com/detail-wide-3.jpg',
      reason: '竖屏详情图自动跳过，最终采用合格横屏作品详情图',
    );
    expect(find.text('测试作者'), findsOneWidget);
    expect(find.text('1280'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('作者页全部作品详情图均为竖屏时，优雅回落星夜/晴空默认远景且浅色窄屏零溢出', (
    tester,
  ) async {
    final prevEvaluator = HeroImageEligibility.debugEvaluator;
    HeroImageEligibility.debugClearCache();
    HeroImageEligibility.debugEvaluator = (_) async => false;
    addTearDown(() {
      HeroImageEligibility.debugEvaluator = prevEvaluator;
      HeroImageEligibility.debugClearCache();
    });

    await _pumpAuthorPage(
      tester,
      videos: const [
        VideoCard(
          id: 'v1',
          title: '竖屏作品',
          coverUrl: 'https://img.example.com/portrait.jpg',
        ),
      ],
      detailHeroCovers: const {
        'v1': 'https://img.example.com/detail-portrait.jpg',
      },
      viewport: const Size(520, 800),
      brightness: Brightness.light,
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      find.descendant(
        of: find.byKey(const Key('author_hero_backdrop')),
        matching: find.byType(ProfileAmbientBackdrop),
      ),
      findsOneWidget,
      reason: '无合格横图时展示星夜/晴空默认远景',
    );
    expect(tester.takeException(), isNull);
  });
}
