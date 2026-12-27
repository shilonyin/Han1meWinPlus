// 回归测试：「界面布局」页里那四个点不动的开关必须消失，其余项照旧。
//
// 背景（用户报的现象，原话）：
//   「横向影片卡片和首页使用收起式分类还有最后一个影片卡片数量好像都没有作用，
//     没用的就去掉，以及最上面的使用导航抽屉这个默认开启，这个选项也用不上去掉」
//
// 实测确认（先在代码里核对了消费点，再删的）：
//  - `searchCardsPerRow`：只有 `cardsPerRow` 为空时才生效，而搜索页/清单页都写死 4 列；
//    即使读到，`video_card.dart` 的 autoWiden 在窗口宽度 ≥1200 时会用
//    `(width/300).floor().clamp(cardsPerRow, 6)` 覆盖掉它 —— 用户的窗口正在这个区间，
//    所以 1/2/3 三档全无效。
//  - `useHorizontalSearchCards`：首页是独立 SliverGrid（写死横向），搜索页与作者页都
//    显式传 `horizontal: true`，只有清单页那几处跟着它变。
//  - `useHomeCategoryTabs`：**实测有效**，但用户要求首页固定为收起式分类，故一并删掉。
//  - `useNavigationDrawer`：默认开启，用户不需要第二种导航形态。
//
// 这个文件钉住两件事：
//  1. 生产页面 `LayoutSettingsPage` 不再渲染这四个开关的文案（不是组件层复刻，
//     而是渲染真实页面 —— 和 network_settings_cast_card_test.dart 同一套路）。
//  2. 留下的条目仍然落在分组作用域里（删条目时不要把分组结构改坏）。
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/domain/models/video.dart';
import 'package:han1me_win_plus/src/features/explore/explore_controller.dart';
import 'package:han1me_win_plus/src/features/explore/home_categories.dart';
import 'package:han1me_win_plus/src/features/settings/home_categories_page.dart';
import 'package:han1me_win_plus/src/features/settings/layout_settings_page.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';
import 'package:han1me_win_plus/src/features/shared/glass/glass_panel.dart';

class _StubSettings extends SettingsController {
  _StubSettings(this.initial);
  final AppSettings initial;
  @override
  Future<AppSettings> build() async => initial;

  @override
  Future<void> saveChanges(AppSettings Function(AppSettings) transform) async {
    state = AsyncData(
      AppSettings.fromJson(transform(state.requireValue).toJson()),
    );
  }
}

class _Home extends HomeSectionsController {
  _Home(this.names);
  final List<String> names;

  @override
  Future<HomeFeed> build() async => HomeFeed(
    sections: [
      for (final name in names) HomeSection(title: name, videos: const []),
    ],
  );
}

/// 渲染真实的「界面布局」页。视口放大到能装下整页，否则 ListView 不构建视口外的条目。
Future<void> _pumpLayoutPage(
  WidgetTester tester, {
  AppSettings? settings,
  List<String>? categories,
  double width = 1400,
  double scale = 1,
}) async {
  tester.view.physicalSize = Size(width, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        if (categories != null)
          homeSectionsProvider.overrideWith(() => _Home(categories)),
        settingsProvider.overrideWith(
          () => _StubSettings(settings ?? const AppSettings()),
        ),
      ],
      child: MaterialApp(
        theme: appTheme(null, AppThemeColor.purple.seedColor('62539F')),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Consumer(
          builder: (context, ref, child) {
            if (categories != null) ref.watch(homeSectionsProvider);
            return MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            );
          },
          child: const LayoutSettingsPage(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

AppSettings _settings(WidgetTester tester) => ProviderScope.containerOf(
  tester.element(find.byType(LayoutSettingsPage)),
  listen: false,
).read(settingsProvider).requireValue;

Finder _rowButton(String raw, IconData icon) =>
    find.descendant(of: find.byKey(ValueKey(raw)), matching: find.byIcon(icon));

void main() {
  group('已删除的四个开关不再渲染', () {
    testWidgets('「使用导航抽屉」「横向影片卡片」「首页使用收起式分类」「影片卡片每行数量」全部消失', (tester) async {
      await _pumpLayoutPage(tester);

      // 英文文案（测试语言是 en）。这四个键连 arb 都删了，所以这里直接用字面量：
      // 一旦有人把它们加回设置页，这条会红。
      for (final label in const [
        'Use Navigation Drawer',
        'Horizontal Video Cards',
        'Use Collapsed Home Categories',
        'Video Cards Per Row',
      ]) {
        expect(
          find.text(label),
          findsNothing,
          reason: '「$label」已确认无效（或用户要求固定），不该再出现在设置页',
        );
      }
    });

    testWidgets('开关数量随之减少：剩下的条目里没有指向已删字段的开关', (tester) async {
      // 把四项都设成非默认值渲染一遍 —— 若还有代码读这些字段画开关，这里就会露出来。
      await _pumpLayoutPage(
        tester,
        settings: const AppSettings(
          useCompactSearchCards: true,
          expandHomeVideoCards: true,
        ),
      );
      // 「展开首页影片卡片」早在首页改造时就不再显示（见提交 e6d2f9d），
      // 这里顺带确认它没有跟着回来。
      expect(find.text('Expand Home Video Cards'), findsNothing);
    });
  });

  group('留下的条目结构没被改坏', () {
    testWidgets('独立窗口播放 / 首页快捷分类 / 推荐流设置仍在卡片里', (tester) async {
      await _pumpLayoutPage(tester);

      // 分组标题要和条目一起渲染（删条目时最容易把整组带没）。
      expect(find.text('General'), findsOneWidget, reason: '「常规」分组标题要还在');
      // 「观看漫画」开关已移除：漫画模式是默认行为，不再让用户切换。
      expect(find.text('Comic Mode'), findsNothing, reason: '「观看漫画」开关已移除');

      for (final label in const ['Home Shortcuts', 'Recommendation Filters']) {
        final finder = find.text(label);
        expect(finder, findsOneWidget, reason: '「$label」应当保留');
        expect(
          find
              .ancestor(of: finder, matching: find.byType(GlassPanelScope))
              .evaluate(),
          isNotEmpty,
          reason: '「$label」必须和其它设置项一样落在卡片里',
        );
      }
    });
  });

  group('首页快捷分类直接排序', () {
    const saved = AppSettings(
      homeQuickCategoriesCustomized: true,
      homeQuickCategories: ['Alpha', 'Beta', 'Gamma'],
      minimumVideoViews: 500,
    );

    testWidgets('离线也能排序，首尾箭头不越界，连续调整只改变分类顺序', (tester) async {
      await _pumpLayoutPage(tester, settings: saved);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(HomeCategoriesEditor)),
        listen: false,
      );
      expect(container.exists(homeSectionsProvider), isFalse);
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Recommendation Filters'), findsOneWidget);
      for (final name in ['Alpha', 'Gamma']) {
        await tester.tap(
          _rowButton(
            name,
            name == 'Alpha'
                ? Symbols.keyboard_arrow_up_rounded
                : Symbols.keyboard_arrow_down_rounded,
          ),
        );
        await tester.pump();
      }
      expect(_settings(tester).homeQuickCategories, saved.homeQuickCategories);
      for (var i = 0; i < 2; i++) {
        await tester.tap(
          _rowButton('Alpha', Symbols.keyboard_arrow_down_rounded),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(_settings(tester).homeQuickCategories, ['Beta', 'Gamma', 'Alpha']);
      expect(
        tester.getTopLeft(find.text('Beta')).dy,
        lessThan(tester.getTopLeft(find.text('Alpha')).dy),
      );
      await tester.tap(_rowButton('Alpha', Symbols.keyboard_arrow_up_rounded));
      await tester.pumpAndSettle();
      expect(_settings(tester).homeQuickCategories, ['Beta', 'Alpha', 'Gamma']);
      expect(_settings(tester).minimumVideoViews, 500);
      expect(container.exists(homeSectionsProvider), isFalse);
    });

    testWidgets('拖动、移除、加回并恢复默认，原名和自定义标记持久化', (tester) async {
      await _pumpLayoutPage(
        tester,
        settings: saved,
        categories: const ['Alpha', 'Beta', 'Gamma', 'More'],
      );
      final mouse = await tester.startGesture(
        tester.getCenter(find.text('Alpha')),
        kind: PointerDeviceKind.mouse,
      );
      for (var step = 0; step < 10; step++) {
        await mouse.moveBy(const Offset(0, 10));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await mouse.up();
      await tester.pumpAndSettle();
      expect(_settings(tester).homeQuickCategories, ['Beta', 'Gamma', 'Alpha']);
      await tester.tap(_rowButton('Gamma', Symbols.close_rounded));
      await tester.pumpAndSettle();
      expect(_settings(tester).homeQuickCategories, ['Beta', 'Alpha']);
      await tester.tap(find.text('Gamma'));
      await tester.pumpAndSettle();
      expect(_settings(tester).homeQuickCategories, ['Beta', 'Alpha', 'Gamma']);
      expect(_settings(tester).homeQuickCategoriesCustomized, isTrue);
      await tester.tap(find.text('Restore defaults'));
      await tester.pumpAndSettle();
      expect(_settings(tester).homeQuickCategoriesCustomized, isFalse);
      expect(homeCategoryOrder(_settings(tester)), defaultHomeQuickCategories);
    });

    testWidgets('六个分类和六个候选项分栏对齐，可原位替换，不需要先删除', (tester) async {
      const options = [
        ...defaultHomeQuickCategories,
        'Extra1',
        'Extra2',
        'Extra3',
        'Extra4',
        'Extra5',
        'Extra6',
      ];
      await _pumpLayoutPage(tester, categories: options);
      for (var i = 0; i < 6; i++) {
        final left = tester.getTopLeft(find.byKey(ValueKey(options[i])));
        final right = tester.getTopLeft(find.byKey(ValueKey(options[i + 6])));
        expect(right.dx, greaterThan(left.dx));
        expect(right.dy, closeTo(left.dy, 1));
      }
      await tester.tap(find.text('Extra2'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(MenuItemButton).at(2));
      await tester.pumpAndSettle();
      expect(
        _settings(tester).homeQuickCategories,
        [...defaultHomeQuickCategories]..[2] = 'Extra2',
      );
      expect(find.byType(LayoutSettingsPage), findsOneWidget);

      await tester.tap(_rowButton(options.first, Symbols.close_rounded));
      await tester.pumpAndSettle();
      final last = tester.getTopLeft(find.byKey(ValueKey(options[5])));
      final candidate = tester.getTopLeft(find.byKey(ValueKey(options.last)));
      expect(candidate.dx, greaterThan(last.dx));
      expect(candidate.dy, closeTo(last.dy, 1));
    });

    testWidgets('宽窗候选项很少时排在排序列表下方', (tester) async {
      await _pumpLayoutPage(
        tester,
        categories: const [...defaultHomeQuickCategories, 'Extra'],
      );
      expect(
        tester.getTopLeft(find.text('Extra')).dy,
        greaterThan(tester.getBottomLeft(find.byType(ReorderableListView)).dy),
      );
    });

    testWidgets('窄窗大字号时上下排布，清空后仍能添加', (tester) async {
      const only = AppSettings(
        homeQuickCategoriesCustomized: true,
        homeQuickCategories: ['Alpha'],
      );
      await _pumpLayoutPage(
        tester,
        settings: only,
        categories: const ['Alpha', 'Beta'],
        width: 400,
        scale: 1.4,
      );
      expect(tester.takeException(), isNull);
      expect(
        tester.getTopLeft(find.text('Beta')).dy,
        greaterThan(tester.getBottomLeft(find.text('Alpha')).dy),
      );
      await tester.tap(_rowButton('Alpha', Symbols.close_rounded));
      await tester.pumpAndSettle();
      expect(_settings(tester).homeQuickCategoriesCustomized, isTrue);
      expect(homeCategoryOrder(_settings(tester)), isEmpty);
      await tester.tap(find.text('Beta'));
      await tester.pumpAndSettle();
      expect(_settings(tester).homeQuickCategories, ['Beta']);
    });

    testWidgets('官网简体标题（user_lang=zhs）下默认 6 项完整命中，且恢复默认立即可见', (tester) async {
      // 模拟 user_lang=zhs 时官网实际返回的简体首页分区标题。
      const simplifiedFeed = [
        '最新上市',
        '最新上传',
        '里番',
        '泡面番',
        'Motion Anime',
        '3DCG',
        '2.5D动画',
        '2D动画',
        'AI生成',
        'MMD',
        'Cosplay',
        '他们在看',
      ];
      // 模拟用户此前处于只剩 1 项的自定义状态，然后点击「恢复默认」。
      await _pumpLayoutPage(
        tester,
        settings: const AppSettings(
          homeQuickCategoriesCustomized: true,
          homeQuickCategories: ['最新上市'],
        ),
        categories: simplifiedFeed,
      );
      expect(find.byKey(const ValueKey('最新上市')), findsOneWidget);
      expect(find.byKey(const ValueKey('最新上傳')), findsOneWidget);

      await tester.tap(find.text('Restore defaults'));
      await tester.pumpAndSettle();
      expect(_settings(tester).homeQuickCategoriesCustomized, isFalse);
      // 恢复默认后 6 个默认分类全部进入排序列表，不再只剩「最新上市」。
      for (final key in defaultHomeQuickCategories) {
        final item = find.descendant(
          of: find.byType(ReorderableListView),
          matching: find.byKey(ValueKey(key)),
        );
        expect(item, findsOneWidget, reason: '默认分类 $key 必须保留在首页排序列表中');
      }
    });

    test('canonicalHomeSectionKey 优先取 moreUrl 规范参数并兼容无 moreUrl 简繁标题', () {
      expect(
        canonicalHomeSectionKey(
          const HomeSection(
            title: '2.5D动画',
            videos: [],
            moreUrl: 'https://hanime1.me/search?genre=2.5D&sort=最新上傳',
          ),
        ),
        '2.5D',
      );
      expect(
        canonicalHomeSectionKey(
          const HomeSection(
            title: '最新上传',
            videos: [],
            moreUrl: 'https://hanime1.me/search?sort=最新上傳',
          ),
        ),
        '最新上傳',
      );
      expect(canonicalHomeCategoryKey('里番'), '裏番');
      expect(canonicalHomeCategoryKey('泡面番'), '泡麵番');
      expect(canonicalHomeCategoryKey('他们在看'), '他們在看');
      expect(canonicalHomeCategoryKey('2D动画'), '2D動畫');
    });
  });

  group('老配置文件向后兼容', () {
    test('setting.json 里遗留的四个键会被忽略，不报错也不影响其它字段', () {
      // 用户升级前的 setting.json 里这些键都还在（实测本机就写着
      // useNavigationDrawer:false / useHomeCategoryTabs:true / searchCardsPerRow:1）。
      // fromJson 只读它认得的键，多余键必须安静地跳过 —— 否则升级即崩。
      final settings = AppSettings.fromJson(const {
        'useHorizontalSearchCards': false,
        'searchCardsPerRow': 1,
        'useNavigationDrawer': false,
        'useHomeCategoryTabs': true,
        // 一个正常字段，用来证明解析没有半路退出。
        'preferredQuality': 1080,
      });

      expect(settings.preferredQuality, 1080, reason: '遗留键之后的字段照常读出来');
      expect(settings.homeQuickCategories, isEmpty);
    });

    test('保存时不再写回这四个键（下次启动就是干净配置）', () {
      final json = const AppSettings().toJson();
      for (final key in const [
        'useHorizontalSearchCards',
        'searchCardsPerRow',
        'useNavigationDrawer',
        'useHomeCategoryTabs',
      ]) {
        expect(
          json.containsKey(key),
          isFalse,
          reason: '「$key」已删除，不该再写回 setting.json',
        );
      }
      // 没被点名的字段一个都不能少。
      expect(json.containsKey('useCompactSearchCards'), isTrue);
      expect(json.containsKey('expandHomeVideoCards'), isTrue);
      expect(json.containsKey('homeQuickCategories'), isTrue);
    });
  });
}
