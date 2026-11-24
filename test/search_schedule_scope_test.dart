import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/data/assets/search_option_catalog.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_api.dart' show SearchResult;
import 'package:han1me_win_plus/src/domain/models/search_query.dart';
import 'package:han1me_win_plus/src/features/search/search_controller.dart';
import 'package:han1me_win_plus/src/features/search/search_page.dart';
import 'package:han1me_win_plus/src/features/search/yume_schedule_view.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';

class _StubSettings extends SettingsController {
  _StubSettings(this._value);
  final AppSettings _value;

  @override
  Future<AppSettings> build() async => _value;
}

class _StubHistory extends SearchHistoryController {
  @override
  Future<List<SearchQuery>> build() async => const [];
}

SearchOptionCatalog _catalog() => SearchOptionCatalog(
  genres: SearchOptionGroup(const []),
  sorts: SearchOptionGroup(const []),
  durations: SearchOptionGroup(const []),
  releaseDates: SearchOptionGroup(const []),
  tags: const {},
);

Future<void> _pumpSearchPage(WidgetTester tester, String genre) async {
  final container = ProviderContainer(
    overrides: [
      settingsProvider.overrideWith(() => _StubSettings(AppSettings())),
      searchHistoryProvider.overrideWith(() => _StubHistory()),
      searchOptionCatalogProvider.overrideWith((ref) async => _catalog()),
      searchResultsProvider.overrideWith(
        (ref, _) async => const SearchResult(items: [], page: 1, totalPages: 1),
      ),
    ],
  );
  addTearDown(container.dispose);
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: appTheme(null, const Color(0xffb3265a), brightness: Brightness.dark),
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: SearchPage(
            request: SearchRouteRequest(
              initialQuery: SearchQuery(genre: genre),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('新番预告使用放送表', (tester) async {
    await _pumpSearchPage(tester, '新番預告');

    expect(find.byType(WeeboxScheduleHero), findsOneWidget);
    expect(find.text('放送表'), findsOneWidget);
  });

  testWidgets('里番保留分类浏览而不是放送表', (tester) async {
    await _pumpSearchPage(tester, '里番');

    expect(find.byType(WeeboxScheduleHero), findsNothing);
    expect(find.text('放送表'), findsNothing);
    expect(find.text('里番'), findsWidgets);
  });

  testWidgets('泡面番保留分类浏览而不是放送表', (tester) async {
    await _pumpSearchPage(tester, '泡面番');

    expect(find.byType(WeeboxScheduleHero), findsNothing);
    expect(find.text('放送表'), findsNothing);
    expect(find.text('泡面番'), findsWidgets);
  });
}
