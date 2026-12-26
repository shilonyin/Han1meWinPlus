// 回归测试：浅色主题下，详情页 Hero / 顶栏上的文字与控件必须清晰可辨。
//
// 背景：浅色主题的详情页出现过一整类"看不见"——
//   · 主按钮是不透明深底，前景却用了随主题的墨色，浅色下深字压深底，标签整颗消失；
//   · 圆形图标按钮是白玻璃 + 白图标，压在浅色封面上等同不存在；
//   · 标签胶囊是白色半透明底，没有边界；
//   · 元信息行、顶栏未选中项压在只隔一层薄纱的插图上，深封面时对比度掉到 3:1 上下。
//
// 这里不靠肉眼：把页面真实渲染出来，逐个文字向上找"用户实际看到的不透明底色"，
// 再按 WCAG 算对比度。底色取决于画面的（渐变、图片）不在这里判，交给令牌级的断言。
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/color_contrast.dart';
import 'package:han1me_win_plus/src/core/developer_mode.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/data/local/library_repository.dart';
import 'package:han1me_win_plus/src/domain/models/account.dart';
import 'package:han1me_win_plus/src/domain/models/video.dart';
import 'package:han1me_win_plus/src/features/account/account_controller.dart';
import 'package:han1me_win_plus/src/features/navigation/app_shell.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';
import 'package:han1me_win_plus/src/features/shared/app_logo_lockup.dart';
import 'package:han1me_win_plus/src/features/shared/hero_banner_backdrop.dart';
import 'package:han1me_win_plus/src/features/shared/hero_theme.dart';
import 'package:han1me_win_plus/src/features/video/back_pill_button.dart';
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

const _video = VideoDetail(
  id: 'v1',
  title: '村又小姐的爱情 2',
  sources: [VideoSource(quality: '1080p', url: 'https://example.invalid/v.mp4')],
  tags: [VideoTag(name: 'OL'), VideoTag(name: '1080p'), VideoTag(name: '巨乳')],
  playlist: [],
  related: [],
  genre: 'Queen Bee',
  artist: 'Queen Bee',
  rating: '99%',
  uploadDate: '2026-11-08',
  duration: '19:27',
  views: '143.7萬次',
  commentCount: 52,
  description: 'みんなから慕われている上司。',
);

/// 浅色 Hero 文字下方"最坏情况"的底色：封面不被压暗，只隔一层薄纱；
/// 遇到偏暗的插图，文字所在的这一段大致就是这个亮度。
const _veiledDarkCover = Color(0xFFBFC2CA);

/// 顶栏浮层下方"最坏情况"的封面：偏亮的插图。
/// 顶栏不再用浅色薄纱，那层白雾会把插图洗成一片发白；改成近黑遮罩压暗，
/// 实际底色由 [navDimmedCover] 按遮罩厚度算出来。
const _brightCover = Color(0xFF8A8D96);

/// [cover] 被顶栏遮罩压过一道之后的底色。
Color navDimmedCover(Color scrim, double alpha, Color cover) =>
    Color.lerp(scrim, cover, alpha)!;

/// Hero 相关的取色函数在给定明暗下的结果。
Future<Map<String, Color>> _heroTokens(
  WidgetTester tester,
  Brightness brightness,
) async {
  final colors = <String, Color>{};
  await tester.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
      theme: ThemeData(brightness: brightness),
      home: Builder(
        builder: (context) {
          colors['ink'] = heroInkOf(context);
          colors['subtle'] = heroInkSubtleOf(context);
          colors['genre'] = heroGenreInkOf(context);
          colors['tagFill'] = heroTagFillOf(context);
          colors['tagBorder'] = heroTagBorderOf(context) ?? Colors.transparent;
          colors['navScrim'] = heroNavScrimColorsOf(context).first;
          colors['navInk'] = navInkOf(context);
          colors['navSubtle'] = navInkSubtleOf(context);
          return const SizedBox.shrink();
        },
      ),
    ),
  );
  return colors;
}

/// 文字最终生效的颜色：自身样式合并上层默认文字样式。
Color? _textColor(Text text, Element element) =>
    DefaultTextStyle.of(element).style.merge(text.style).color;

Color _iconColor(WidgetTester tester, Finder icon) => tester
    .renderObject<RenderParagraph>(
      find.descendant(of: icon, matching: find.byType(RichText)),
    )
    .text.style!.color!;

/// 从 [element] 向上找"用户实际看到的不透明底色"。
///
/// 逐层把半透明色往下合成，遇到第一层不透明色即停。
/// 底色取决于画面的（渐变、图片）返回 null —— 这种情况不在这里判。
Color? _visibleBackground(Element element) {
  Color? stacked;
  Color? result;
  var unknown = false;
  element.visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    Color? color;
    if (widget is Container) {
      final decoration = widget.decoration;
      if (decoration is BoxDecoration) {
        if (decoration.gradient != null) {
          unknown = true;
          return false;
        }
        color = decoration.color;
      }
      color ??= widget.color;
    } else if (widget is DecoratedBox) {
      final decoration = widget.decoration;
      if (decoration is BoxDecoration) {
        if (decoration.gradient != null) {
          unknown = true;
          return false;
        }
        color = decoration.color;
      }
    } else if (widget is ColoredBox) {
      color = widget.color;
    } else if (widget is Material && widget.type != MaterialType.transparency) {
      color = widget.color;
    }
    if (color != null) {
      stacked = stacked == null ? color : Color.alphaBlend(stacked!, color);
      if (stacked!.a >= 1) {
        result = stacked;
        return false;
      }
    }
    return true;
  });
  return unknown ? null : result;
}

/// [finder] 命中的文字：颜色、它实际压着的不透明底色、两者对比度。
({Color foreground, Color background, double ratio}) _textOn(
  WidgetTester tester,
  Finder finder,
) {
  final element = tester.element(finder);
  final foreground = _textColor(tester.widget<Text>(finder), element);
  final background = _visibleBackground(element);
  expect(foreground, isNotNull, reason: '文字没有可判定的颜色：$finder');
  expect(background, isNotNull, reason: '文字的底色不是不透明色：$finder');
  return (
    foreground: foreground!,
    background: background!,
    ratio: contrastRatio(foreground, background),
  );
}

/// 离 [finder] 最近的那个带 BoxDecoration 的 Container。
BoxDecoration _nearestBox(WidgetTester tester, Finder finder) {
  final container = tester
      .widget<Container>(
        find.ancestor(of: finder, matching: find.byType(Container)).first,
      );
  return container.decoration! as BoxDecoration;
}

Widget _app(Brightness brightness, {required Widget home}) => MaterialApp(
  theme: appTheme(null, const Color(0xffb3265a), brightness: brightness),
  locale: const Locale('zh'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Material(child: home),
);

/// 渲染真实的沉浸式详情页（仓库、书库、账号、评论都换成替身）。
Future<void> _pumpDetail(WidgetTester tester, Brightness brightness) async {
  final container = ProviderContainer(
    overrides: [
      settingsProvider.overrideWith(() => _StubSettings(AppSettings())),
      libraryProvider.overrideWith(_StubLibrary.new),
      accountProvider.overrideWith(_AccountStub.new),
      commentsProvider(
        'v1',
      ).overrideWith((ref) async => const CommentPage(comments: [])),
    ],
  );
  addTearDown(container.dispose);
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: _app(
        brightness,
        home: VideoDetailImmersiveView(
          video: _video,
          onBack: () {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    // 开发者模式让所有封面变成纯色块：不发网络请求，底色也就确定。
    final previous = developerMode.value;
    developerMode.value = true;
    addTearDown(() => developerMode.value = previous);
  });

  group('Hero 取色：浅色下文字要压得住只隔一层薄纱的插图', () {
    testWidgets('浅色次级文字在白底和偏暗插图上都达标，且仍比标题浅', (tester) async {
      final light = await _heroTokens(tester, Brightness.light);

      expect(contrastRatio(light['subtle']!, Colors.white), greaterThanOrEqualTo(7));
      expect(
        contrastRatio(light['subtle']!, _veiledDarkCover),
        greaterThanOrEqualTo(accessibleTextMinContrast),
        reason: '元信息行、顶栏未选中项用的是这一档',
      );
      expect(
        contrastRatio(light['ink']!, _veiledDarkCover),
        greaterThanOrEqualTo(7),
        reason: '标题压在插图上也要清楚',
      );
      // 标题与次级文字必须仍然分得出层次，否则等于把所有字都涂成一样黑。
      expect(
        contrastRatio(light['ink']!, Colors.white),
        greaterThan(contrastRatio(light['subtle']!, Colors.white) + 3),
      );
    });

    testWidgets('浅色分类红字达到正文对比度，深色保持原样', (tester) async {
      final light = await _heroTokens(tester, Brightness.light);
      final dark = await _heroTokens(tester, Brightness.dark);

      expect(
        contrastRatio(light['genre']!, Colors.white),
        greaterThanOrEqualTo(accessibleTextMinContrast),
      );
      expect(dark['genre'], const Color(0xFFFF3B47));
    });

    testWidgets('浅色标签胶囊是不透明底 + 描边；深色沿用深玻璃不加边', (tester) async {
      final light = await _heroTokens(tester, Brightness.light);
      final dark = await _heroTokens(tester, Brightness.dark);

      expect(light['tagFill']!.a, 1, reason: '半透明白底会直接融进浅色封面');
      expect(light['tagBorder']!.a, greaterThan(0), reason: '浅色下要靠描边立住胶囊的边界');
      expect(
        contrastRatio(light['ink']!, light['tagFill']!),
        greaterThanOrEqualTo(accessibleTextMinContrast),
      );
      expect(dark['tagBorder'], Colors.transparent);
    });

    testWidgets('深色主题的取色不被这次改动波及', (tester) async {
      final dark = await _heroTokens(tester, Brightness.dark);

      expect(dark['ink'], Colors.white);
      expect(dark['subtle'], Colors.white70);
    });
  });

  group('详情页返回胶囊', () {
    for (final brightness in Brightness.values) {
      testWidgets('$brightness 下白字/墨字都压得住胶囊底', (tester) async {
        await tester.pumpWidget(
          _app(
            brightness,
            home: Center(
              child: BackPillButton(onTap: () {}),
            ),
          ),
        );

        final on = _textOn(tester, find.text('返回'));
        expect(on.ratio, greaterThanOrEqualTo(accessibleTextMinContrast));
      });
    }
  });

  group('详情页 Hero', () {
    for (final brightness in Brightness.values) {
      testWidgets('$brightness 下两颗主操作的文字与图标都看得清', (tester) async {
        await _pumpDetail(tester, brightness);
        final l10n = AppLocalizations.of(
          tester.element(find.byType(VideoDetailImmersiveView)),
        )!;

        for (final label in [l10n.addToPlaylist, l10n.startWatching]) {
          final text = find.text(label);
          final on = _textOn(tester, text);
          expect(
            on.ratio,
            greaterThanOrEqualTo(accessibleTextMinContrast),
            reason: '「$label」压在按钮底 $on 上',
          );
          final icon = find.descendant(
            of: find.ancestor(of: text, matching: find.byType(InkWell)).first,
            matching: find.byType(Icon),
          );
          expect(
            contrastRatio(_iconColor(tester, icon), on.background),
            greaterThanOrEqualTo(accessibleUiMinContrast),
            reason: '「$label」左侧的图标压在按钮底上',
          );
        }
      });

      testWidgets('$brightness 下圆形图标按钮（收藏/下载）看得见', (tester) async {
        await _pumpDetail(tester, brightness);
        final l10n = AppLocalizations.of(
          tester.element(find.byType(VideoDetailImmersiveView)),
        )!;

        for (final tooltip in [l10n.favorite, l10n.download]) {
          final button = find.byTooltip(tooltip);
          final icon = find.descendant(of: button, matching: find.byType(Icon));
          final background = _visibleBackground(tester.element(icon));
          expect(background, isNotNull, reason: '「$tooltip」按钮的底应当是不透明色');
          final color = _iconColor(tester, icon);
          expect(
            contrastRatio(color, background!),
            greaterThanOrEqualTo(accessibleUiMinContrast),
            reason: '「$tooltip」图标压在按钮底上',
          );
        }
      });

      testWidgets('$brightness 下标签胶囊有底、文字清楚', (tester) async {
        await _pumpDetail(tester, brightness);

        final chip = find.text('巨乳');
        final box = _nearestBox(tester, chip);
        expect(box.color, isNotNull);
        expect(box.color!.a, 1, reason: '半透明底压在浅色封面/深色插图上都不稳定');
        final on = _textOn(tester, chip);
        expect(on.ratio, greaterThanOrEqualTo(accessibleTextMinContrast));
        if (brightness == Brightness.light) {
          expect(box.border, isNotNull, reason: '浅色封面偏白，胶囊要靠描边立住边界');
        }
      });
    }
  });

  group('详情页内容区与顶栏', () {
    testWidgets('浅色下「基本信息」的每一行标签与简介都达到正文对比度', (tester) async {
      await _pumpDetail(tester, Brightness.light);
      final l10n = AppLocalizations.of(
        tester.element(find.byType(VideoDetailImmersiveView)),
      )!;

      for (final label in [
        l10n.views,
        l10n.rating,
        l10n.commentCount,
        l10n.durationLabel,
        l10n.releaseDateTitle,
        l10n.author,
        l10n.categoryLabel,
      ]) {
        final on = _textOn(tester, find.text(label));
        expect(
          on.ratio,
          greaterThanOrEqualTo(accessibleTextMinContrast),
          reason: '「$label」压在内容面板上',
        );
      }
      // 同一句简介在 Hero 和内容面板各出现一次；这里判的是内容面板里那一份。
      final description = _textOn(tester, find.text(_video.description!).last);
      expect(description.ratio, greaterThanOrEqualTo(accessibleTextMinContrast));
    });

    testWidgets('浅色顶栏未选中项用 Hero 次级墨色，浮层有实打实的顶部遮罩', (tester) async {
      final container = ProviderContainer(
        overrides: [
          settingsProvider.overrideWith(() => _StubSettings(AppSettings())),
          accountProvider.overrideWith(_AccountStub.new),
        ],
      );
      addTearDown(container.dispose);
      await tester.runAsync(() async {
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: _app(Brightness.light, home: AppTopNavBar(overlay: true)),
          ),
        );
        await tester.pump();
      });

      final label = find.text('新番');
      final ink = _textColor(tester.widget<Text>(label), tester.element(label))!;
      // 导航栏最外层那层带顶部遮罩渐变的容器。按结构特征找，不按高度找：
      // 导航栏的高度调过几次，写死高度会让这条断言在下次调整时无故失效。
      final bar = tester.widget<Container>(
        find
            .descendant(
              of: find.byType(AppTopNavBar),
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is Container &&
                    widget.decoration is BoxDecoration &&
                    (widget.decoration! as BoxDecoration).gradient
                        is LinearGradient,
              ),
            )
            .first,
      );
      final scrim =
          ((bar.decoration! as BoxDecoration).gradient! as LinearGradient)
              .colors;
      final tokens = await _heroTokens(tester, Brightness.light);
      // 顶栏底是压暗的插图（两种主题同一套），文字一律白色系：
      // 浅色主题那层浅灰白薄纱会把插图洗成一片发白的雾，顶栏像被切掉一截。
      expect(ink, tokens['navSubtle']);
      expect(scrim.first, tokens['navScrim']);
      // 压暗而不是提亮：遮罩色是近黑，不是页面底色。
      expect(scrim.first.computeLuminance(), lessThan(.05),
          reason: '顶栏遮罩必须压暗；浅灰白会把插图洗成一片雾');
      expect(scrim.last.a, 0, reason: '遮罩下沿要褪到透明，不能留下一条实心分界');
      // 偏亮的封面被遮罩压过一道之后，白字仍要达到正文对比度。
      // 浅色主题的图不压暗，遮罩必须比深色厚一档才够。
      final dimmed = navDimmedCover(scrim.first, scrim.first.a, _brightCover);
      expect(
        contrastRatio(ink, dimmed),
        greaterThanOrEqualTo(accessibleTextMinContrast),
        reason: '白字压在压暗后的插图上仍要够清楚',
      );
    });
  });

  group('Hero 背景与页面小卡', () {
    testWidgets('阅读页模式（cornerVignette: false）沿用高浓度左侧薄纱；默认清透模式全站统一使用 HeroCinemaScrim', (
      tester,
    ) async {
      Future<List<Color>> veil(
        Brightness brightness, {
        required bool cornerVignette,
      }) async {
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            theme: ThemeData(brightness: brightness),
            home: Scaffold(
              body: HeroBannerBackdrop(
                imageUrl: '',
                background: Colors.white,
                cornerVignette: cornerVignette,
              ),
            ),
          ),
        );
        final box = tester.widget<DecoratedBox>(
          find.byWidgetPredicate(
            (widget) =>
                widget is DecoratedBox &&
                widget.decoration is BoxDecoration &&
                (widget.decoration as BoxDecoration).gradient
                    is LinearGradient &&
                ((widget.decoration as BoxDecoration).gradient!
                        as LinearGradient)
                    .begin ==
                    Alignment.centerLeft,
          ),
        );
        return ((box.decoration as BoxDecoration).gradient! as LinearGradient)
            .colors;
      }

      // 阅读页模式：保持原有高浓度左侧实底薄纱，守住竖版右侧海报左侧留白。
      final legacyLight = await veil(Brightness.light, cornerVignette: false);
      final legacyDark = await veil(Brightness.dark, cornerVignette: false);
      expect(
        legacyLight.map((color) => color.a),
        heroVeilAlphasOf(Brightness.light),
      );
      expect(
        legacyDark.map((color) => color.a),
        heroVeilAlphasOf(Brightness.dark),
      );
      expect(heroVeilAlphasOf(Brightness.dark), [1, .94, .68, .28, 0, 0]);
      final textColumn = heroVeilStops.indexOf(0.32);
      expect(
        heroVeilAlphasOf(Brightness.light)[textColumn],
        greaterThanOrEqualTo(.8),
      );
      expect(heroVeilAlphasOf(Brightness.light).last, 0);

      // 默认模式（主页 / 分类 / 详情 / 我的 / 作者统一）：采用清透左侧暗角 + 左下聚暗。
      final cinemaLight = await veil(Brightness.light, cornerVignette: true);
      final cinemaDark = await veil(Brightness.dark, cornerVignette: true);
      expect(
        cinemaLight.map((color) => color.a),
        HeroCinemaScrim.sideAlphasOf(false),
      );
      expect(
        cinemaDark.map((color) => color.a),
        HeroCinemaScrim.sideAlphasOf(true),
      );
      expect(cinemaLight.last.a, 0);
      expect(cinemaDark.last.a, 0);
    });

    testWidgets('HeroBannerBackdrop 默认使用 HeroCinemaScrim，显式关闭时（如阅读页）不渲染', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: HeroBannerBackdrop(imageUrl: '', background: Colors.black),
          ),
        ),
      );
      expect(find.byKey(const Key('hero_cinema_scrim')), findsOneWidget);
      expect(
        find.byKey(const Key('hero_left_corner_vignette')),
        findsOneWidget,
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: HeroBannerBackdrop(
              imageUrl: '',
              background: Colors.black,
              cornerVignette: false,
            ),
          ),
        ),
      );
      expect(find.byKey(const Key('hero_cinema_scrim')), findsNothing);
      expect(
        find.byKey(const Key('hero_left_corner_vignette')),
        findsNothing,
      );
    });

    testWidgets('页面上的小卡：浅色是不透明白卡加描边，深色沿用白玻璃不加边', (
      tester,
    ) async {
      for (final brightness in Brightness.values) {
        late BoxDecoration decoration;
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            theme: ThemeData(brightness: brightness),
            home: Builder(
              builder: (context) {
                decoration = heroCardDecorationOf(
                  context,
                  borderRadius: BorderRadius.zero,
                );
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        final light = brightness == Brightness.light;
        expect(decoration.color!.a, light ? 1 : lessThan(1));
        final side = (decoration.border! as Border).top;
        expect(side.style, light ? BorderStyle.solid : BorderStyle.none);
      }
    });
  });

  group('品牌字标', () {
    test('浅色主题用深色字标版本，字标在白底上达到正文对比度', () {
      expect(
        AppLogoLockup.assetFor(Brightness.light),
        'assets/logo_lockup_light.svg',
      );
      expect(
        AppLogoLockup.assetFor(Brightness.dark),
        'assets/logo_lockup.svg',
      );

      final svg = File('assets/logo_lockup_light.svg').readAsStringSync();
      final fills = RegExp('fill="#([0-9A-Fa-f]{6})"')
          .allMatches(svg)
          .map((match) => match.group(1)!)
          .toList();
      // 第一块是品牌粉底、第二块是底上的白 H；其余都是字标。
      final wordmarkColors = [
        for (final hex in fills.skip(2))
          Color(int.parse('FF$hex', radix: 16)),
      ];
      expect(wordmarkColors, isNotEmpty);
      for (final color in wordmarkColors) {
        expect(
          contrastRatio(color, Colors.white),
          greaterThanOrEqualTo(accessibleTextMinContrast),
          reason: '字标压在白色/浅色顶栏上',
        );
      }
    });
  });
}
