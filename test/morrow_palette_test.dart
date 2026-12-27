import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:han1me_win_plus/src/app/app_page_colors.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/app_design_tokens.dart';
import 'package:han1me_win_plus/src/core/app_radius.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/features/shared/hero_theme.dart';
import 'package:han1me_win_plus/src/features/video/player_overlay_surface.dart';

void main() {
  group('morrow 紫调配色', () {
    test('默认紫色主题的种子是 morrow 品牌紫 #7662ba', () {
      expect(AppThemeColor.purple.seedColor('62539F'), const Color(0xff7662ba));
    });

    test('淡染中性面：中性色朝主色插值，不是纯灰', () {
      final theme = appTheme(null, const Color(0xff7662ba));
      final scheme = theme.colorScheme;

      // 正文色本是中性 #1b1b1f，插值后带上主色，不再等于原色。
      expect(scheme.onSurface, isNot(const Color(0xff1b1b1f)));
      // 但必须仍是深色（可读性不能被染色破坏）。
      expect(scheme.onSurface.computeLuminance(), lessThan(0.1));
      // 卡片面比背景亮一档：层级靠明度差区分。
      expect(
        scheme.surface.computeLuminance(),
        greaterThan(scheme.surfaceContainerHighest.computeLuminance()),
      );
    });

    test('分隔线压到 7.5% 不透明度（亮色）/ 13%（暗色）', () {
      final light = appTheme(null, const Color(0xff7662ba)).colorScheme;
      final dark = appTheme(
        null,
        const Color(0xff7662ba),
        brightness: Brightness.dark,
      ).colorScheme;

      expect(light.outlineVariant.a, closeTo(.075, .005));
      expect(dark.outlineVariant.a, closeTo(.13, .005));
    });

    test('暗色中性面同样是紫调深色，而不是纯黑', () {
      final scheme = appTheme(
        null,
        const Color(0xff7662ba),
        brightness: Brightness.dark,
      ).colorScheme;

      expect(scheme.onSurface.computeLuminance(), greaterThan(0.7));
      expect(scheme.surfaceContainerLowest.computeLuminance(), lessThan(0.1));
      // 纯黑会让紫调消失，这里必须带色相。
      expect(scheme.surfaceContainerLowest, isNot(Colors.black));
    });

    test('换主题色时中性面跟着走，不会紫底配蓝强调', () {
      final violet = appTheme(null, const Color(0xff7662ba)).colorScheme;
      final blue = appTheme(null, const Color(0xff00639b)).colorScheme;

      // 同一档中性面在两个种子下必须给出不同结果，说明染色确实跟主色走。
      expect(violet.surface, isNot(blue.surface));
    });

    test('neutralSurfaces: true 时保留纯中性面（播放页 / 自绘标题栏用）', () {
      final scheme = appTheme(
        null,
        AppThemeColor.white.seedColor(''),
        neutralSurfaces: true,
      ).colorScheme;

      expect(scheme.surface, const Color(0xffffffff));
      expect(scheme.surfaceContainerLow, const Color(0xfff7f7fa));
    });

    test('白色主题是真正的极简单色（深色纯白强调+黑字，浅色墨黑强调+白字，不再泛粉或偏青）', () {
      expect(AppThemeColor.white.seedColor(''), const Color(0xffffffff));
      expect(
        AppThemeColor.white.schemeVariant,
        DynamicSchemeVariant.monochrome,
      );
      final dark = appTheme(
        null,
        AppThemeColor.white.seedColor(''),
        brightness: Brightness.dark,
        variant: AppThemeColor.white.schemeVariant,
        neutralSurfaces: AppThemeColor.white.neutralSurfaces,
      ).colorScheme;
      expect(dark.primary, const Color(0xffffffff));
      expect(dark.onPrimary.computeLuminance(), lessThan(0.05));

      final light = appTheme(
        null,
        AppThemeColor.white.seedColor(''),
        brightness: Brightness.light,
        variant: AppThemeColor.white.schemeVariant,
        neutralSurfaces: AppThemeColor.white.neutralSurfaces,
      ).colorScheme;
      expect(light.primary.computeLuminance(), lessThan(0.05));
      expect(light.onPrimary, const Color(0xffffffff));
      expect(light.surface, const Color(0xffffffff));
    });

    testWidgets('白色主题下 onAccentOf 与深底强调色保持零偏色高对比', (tester) async {
      for (final brightness in Brightness.values) {
        late Color onAccent;
        late Color onDark;
        late Color playerSelect;
        final theme = appTheme(
          null,
          AppThemeColor.white.seedColor(''),
          brightness: brightness,
          variant: AppThemeColor.white.schemeVariant,
          neutralSurfaces: AppThemeColor.white.neutralSurfaces,
        );
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey(brightness),
            theme: theme,
            home: Builder(
              builder: (context) {
                onAccent = AppDesignTokens.onAccentOf(context);
                onDark = AppDesignTokens.accentOnDarkOf(context);
                playerSelect = playerSelectionColorOf(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        if (brightness == Brightness.dark) {
          expect(onAccent.computeLuminance(), lessThan(0.05));
        } else {
          expect(onAccent, Colors.white);
        }
        // 播放器与漫画深底上无彩度白色主题必须保持纯白，绝不拉高饱和度变粉或变蓝。
        expect(onDark, Colors.white);
        expect(playerSelect, Colors.white);
        expect(AppDesignTokens.onColor(playerSelect).computeLuminance(), lessThan(0.05));
      }
    });

    test('浮窗带投影且不压暗背景（遮罩透明由 showAppDialog 负责）', () {
      final theme = appTheme(null, const Color(0xff7662ba));
      expect(theme.dialogTheme.elevation, greaterThan(0));
      expect(theme.popupMenuTheme.elevation, greaterThan(0));
      expect(theme.bottomSheetTheme.elevation, greaterThan(0));
      // 卡片仍然零海拔：列表里的卡片不该浮起来。
      expect(theme.cardTheme.elevation, 0);
    });

    test('卡片与弹层统一大圆角、零海拔', () {
      final theme = appTheme(null, const Color(0xff7662ba));
      expect(theme.cardTheme.elevation, 0);
      final shape = theme.cardTheme.shape! as RoundedRectangleBorder;
      // 圆角走 AppRadius 统一档位：卡片这一档是 lg。
      expect(shape.borderRadius, BorderRadius.circular(AppRadius.lg));
    });

    test('AMOLED 保留卡片层次，不再把六层 surface 全压成黑', () {
      final scheme = appTheme(
        null,
        const Color(0xff7662ba),
        brightness: Brightness.dark,
        amoled: true,
      ).colorScheme;

      // 底色与最低层仍是纯黑 —— AMOLED 的省电语义不变。
      expect(scheme.surface, Colors.black);
      expect(scheme.surfaceContainerLowest, Colors.black);
      // 但靠上的容器必须有明度差，否则卡片和背景同为黑、分组边界消失。
      expect(scheme.surfaceContainerHigh.computeLuminance(), greaterThan(0));
      expect(
        scheme.surfaceContainerHighest.computeLuminance(),
        greaterThan(scheme.surfaceContainerLow.computeLuminance()),
      );
      // 纯黑仍占绝大多数面积：最高层也必须很暗，不能变成普通深灰。
      expect(scheme.surfaceContainerHighest.computeLuminance(), lessThan(.05));
    });

    test('深色中性面不用纯黑，保住卡片与画布的层次', () {
      final scheme = appTheme(
        null,
        const Color(0xff7662ba),
        brightness: Brightness.dark,
      ).colorScheme;

      // 页面底色是 #070A12（见 AppPageColors），卡片抬到 #141a26 才浮得起来，
      // 两者都明显亮于纯黑。
      expect(scheme.surfaceContainerLowest, isNot(Colors.black));
      expect(scheme.surface.computeLuminance(), greaterThan(0.01));
      expect(
        scheme.surface.computeLuminance(),
        greaterThan(scheme.surfaceContainerLowest.computeLuminance()),
      );
    });
  });

  group('照 g1455 演示站的两个主题', () {
    test('页面底色取自官方产物：暗色 #070A12、亮色 #F2F2F7', () {
      // 暗色来自演示站 manifest.json 的 background_color / theme_color，
      // 亮色来自官方文档 legibility.md 里 LightPanel.page。
      expect(AppPageColors.dark, const Color(0xff070a12));
      expect(AppPageColors.light, const Color(0xfff2f2f7));
      expect(AppPageColors.of(Brightness.dark), AppPageColors.dark);
      expect(AppPageColors.of(Brightness.light), AppPageColors.light);
    });

    test('两个底色都是中性色，不带主色倾向', () {
      // 玻璃的 tint 本身是中性灰，底色一有彩度，抽出来的每一块都会偏色。
      // 判据用「最大通道与最小通道之差」：低彩度才会小。
      int spread(Color c) {
        final v = <double>[c.r, c.g, c.b]..sort();
        return ((v.last - v.first) * 255).round();
      }

      expect(spread(AppPageColors.dark), lessThan(12));
      expect(spread(AppPageColors.light), lessThan(12));
    });

    test('暗色中性面是蓝黑而不是原来的紫灰', () {
      final scheme = appTheme(
        null,
        const Color(0xff7662ba),
        brightness: Brightness.dark,
      ).colorScheme;

      // 旧配方是 #292634（红>蓝的紫灰）；新配方基色 #141a26 是蓝>红。
      expect(scheme.surface.b, greaterThan(scheme.surface.r));
    });

    test('亮色卡片比页面底色亮，暗色卡片也比页面底色亮', () {
      // 页面底色由 AppBackdrop 画，卡片由 surface 给 —— 卡片必须抬起来才分得出层级。
      expect(
        const Color(0xffffffff).computeLuminance(),
        greaterThan(AppPageColors.light.computeLuminance()),
      );
      expect(
        const Color(0xff141a26).computeLuminance(),
        greaterThan(AppPageColors.dark.computeLuminance()),
      );
    });
  });

  group('内置开源可变字体与防伪粗体守卫', () {
    test('字体栈走内置 Han1me Sans 可变字体，并保留系统繁简与 Emoji 兜底', () {
      final theme = appTheme(null, AppThemeColor.white.seedColor(''));
      final body = theme.textTheme.bodyMedium!;
      expect(body.fontFamily, 'Han1me Sans');
      expect(
        body.fontFamilyFallback,
        containsAllInOrder(['Microsoft YaHei', 'Microsoft JhengHei']),
      );
      expect(body.fontFamilyFallback, isNot(contains('Microsoft YaHei UI')));
      expect(cinemaHeroTitleLineHeight, greaterThanOrEqualTo(1.16));
      expect(File('assets/fonts/Han1meSans.ttf').existsSync(), isTrue);
      expect(File('assets/fonts/Han1meSans_OFL.txt').existsSync(), isTrue);
    });

    testWidgets('Han1me Sans 可变字体在 w400/w500/w600/w700 下按真实 wght 轴逐档递增', (tester) async {
      await tester.runAsync(() async {
        final bytes = File('assets/fonts/Han1meSans.ttf').readAsBytesSync();
        final loader = FontLoader('Han1me Sans Test')
          ..addFont(Future.value(ByteData.sublistView(bytes)));
        await loader.load();

        Future<int> inkFor(FontWeight weight) async {
          final builder = ui.ParagraphBuilder(
            ui.ParagraphStyle(
              fontFamily: 'Han1me Sans Test',
              fontSize: 48,
              fontWeight: weight,
            ),
          )..addText('危險同學會求生');
          final paragraph = builder.build()
            ..layout(const ui.ParagraphConstraints(width: 600));
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder);
          canvas.drawParagraph(paragraph, Offset.zero);
          final picture = recorder.endRecording();
          final image = await picture.toImage(400, 80);
          final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          var alphaSum = 0;
          for (var i = 3; i < data.lengthInBytes; i += 4) {
            alphaSum += data.getUint8(i);
          }
          image.dispose();
          picture.dispose();
          return alphaSum;
        }

        final w400 = await inkFor(FontWeight.w400);
        final w500 = await inkFor(FontWeight.w500);
        final w600 = await inkFor(FontWeight.w600);
        final w700 = await inkFor(FontWeight.w700);
        expect(w400, greaterThan(0));
        expect(w500, greaterThan(w400), reason: 'w500 必须比 w400 更粗（真实 wght 轴插值）');
        expect(w600, greaterThan(w500), reason: 'w600 必须比 w500 更粗（真实 wght 轴插值）');
        expect(w700, greaterThan(w600), reason: 'w700 必须比 w600 更粗（真实 wght 轴插值）');
      });
    });

    test('lib/src 下不使用 w800 / w900 避免生僻字回落微软雅黑时触发伪粗体糊字', () {
      final hits = <String>[];
      final pattern = RegExp(r'\bFontWeight\.w(?:800|900)\b');
      for (final entity in Directory('lib/src').listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final lines = entity.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final line = lines[i].trimLeft();
          if (line.startsWith('//')) continue;
          if (pattern.hasMatch(line)) {
            hits.add('${entity.path}:${i + 1}: $line');
          }
        }
      }
      expect(hits, isEmpty, reason: 'Windows 微软雅黑最高物理字重为 700，w800/w900 会触发伪粗体糊字');
    });

    testWidgets('白色单色主题下醒目品牌色与 HeroSpotlightBadge 保持高饱和鲜明与醒目字号', (
      tester,
    ) async {
      for (final brightness in Brightness.values) {
        final whiteTheme = appTheme(
          null,
          AppThemeColor.white.seedColor(''),
          brightness: brightness,
          variant: AppThemeColor.white.schemeVariant,
          neutralSurfaces: AppThemeColor.white.neutralSurfaces,
        );
        late Color spotlight;
        late Color heat;
        late Color heatSolid;
        late Color rating;
        await tester.pumpWidget(
          MaterialApp(
            theme: whiteTheme,
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  spotlight = AppDesignTokens.brandSpotlightOf(context);
                  heat = AppDesignTokens.brandHeatOf(context);
                  heatSolid = AppDesignTokens.brandHeatSolidOf(context);
                  rating = AppDesignTokens.ratingHighlightOf(context);
                  return const HeroSpotlightBadge(
                    icon: Symbols.local_fire_department_rounded,
                    label: '热门推荐',
                  );
                },
              ),
            ),
          ),
        );
        await tester.pump();
        for (final color in [spotlight, heat, heatSolid, rating]) {
          expect(
            HSLColor.fromColor(color).saturation,
            greaterThan(0.65),
            reason: '$brightness 白色主题下醒目品牌与数据色不应退化为黑白灰：$color',
          );
        }
        final badgeText = tester.widget<Text>(find.text('热门推荐'));
        expect(badgeText.style?.fontSize, greaterThanOrEqualTo(14.0));
        expect(badgeText.style?.color, Colors.white);
      }
    });
  });
}
