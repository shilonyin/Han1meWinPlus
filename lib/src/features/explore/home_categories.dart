import '../../../l10n/app_localizations.dart';
import '../../core/settings.dart';
import '../../data/assets/search_option_catalog.dart';
import '../../data/remote/jav/jav_site.dart';
import '../../domain/models/video.dart';

const int maxHomeQuickCategories = 6;

// 站点把「他們在看」排在最后，直接截取前六项会漏掉它。
const defaultHomeQuickCategories = [
  '最新上市',
  '最新上傳',
  '裏番',
  '泡麵番',
  '他們在看',
  '2D動畫',
];

/// 顺序按站点原名保存。主动清空后首页回退到站点顺序，设置页仍保留空选择。
List<String> homeCategoryOrder(AppSettings? settings) =>
    settings != null && settings.homeQuickCategoriesCustomized
    ? settings.homeQuickCategories
    : defaultHomeQuickCategories;

/// 把站点的分类名换成当前语言下的名字（找不到就用原名）。首页分区与「首页快捷分类」
/// 设置页都用它，保证两处显示一致。
///
/// AV 视频源（missav 等）的分区名是我们自己定的，存成 `jav:new` 这样的文案键，
/// 所以先查这一张表；hanime1 的分类名才需要去 catalog 里翻。
String localizedHomeSectionTitle(
  HomeSection section,
  SearchOptionCatalog? catalog,
  String locale, {
  AppLocalizations? l10n,
}) {
  final javLabel = _javSectionTitle(l10n, javSectionKey(section.title));
  if (javLabel != null) return javLabel;
  if (catalog == null) return section.title;
  final uri = Uri.tryParse(section.moreUrl ?? '');
  final genre = uri?.queryParameters['genre'];
  final sort = uri?.queryParameters['sort'];
  return (genre == null ? null : catalog.genres.localize(genre, locale)) ??
      (sort == null ? null : catalog.sorts.localize(sort, locale)) ??
      catalog.genres.localize(section.title, locale) ??
      catalog.sorts.localize(section.title, locale) ??
      section.title;
}

String? _javSectionTitle(AppLocalizations? l10n, String? key) => switch (key) {
  'new' => l10n?.javNew,
  'latest' => l10n?.latest,
  'uncensored' => l10n?.javUncensored,
  'subtitles' => l10n?.javSubtitles,
  'hot' => l10n?.javHot,
  'popular' => l10n?.popular,
  'topRated' => l10n?.javTopRated,
  'byCategory' => l10n?.javByCategory,
  'amateur' => l10n?.javAmateur,
  _ => null,
};
