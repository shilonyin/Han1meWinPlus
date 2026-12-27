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

/// 顺序按规范分类键保存。主动清空后首页回退到站点顺序，设置页仍保留空选择。
List<String> homeCategoryOrder(AppSettings? settings) =>
    settings != null && settings.homeQuickCategoriesCustomized
    ? settings.homeQuickCategories
    : defaultHomeQuickCategories;

/// 站点在 `user_lang=zhs` 简体模式下会把首页分区标题翻成简体（如「最新上传」「里番」「泡面番」
/// 「他们在看」「2D动画」「2.5D动画」），而默认配置、旧版存档与搜索查询参数用的是繁体规范键。
/// 用静态别名表兜底，确保即便 `SearchOptionCatalog` 尚未加载完成的首帧也能准确归并。
const Map<String, String> _homeCategoryAliases = <String, String>{
  '最新上传': '最新上傳',
  '里番': '裏番',
  '泡面番': '泡麵番',
  '他们在看': '他們在看',
  '2D动画': '2D動畫',
  '2D動画': '2D動畫',
  '2.5D动画': '2.5D',
  '2.5D動畫': '2.5D',
  '3D动画': '3DCG',
  '3D動畫': '3DCG',
  '本周排行': '本週排行',
  '观看次数': '觀看次數',
  '点赞比例': '讚好比例',
  '时长最长': '時長最長',
  '新番预告': '新番預告',
  '新番预告片': '新番預告',
  '新番預告片': '新番預告',
};

/// 把分类名（简体、繁体或异体写法）归一到跨语言稳定的规范键。
String canonicalHomeCategoryKey(String raw, [SearchOptionCatalog? catalog]) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty || javSectionKey(trimmed) != null) return trimmed;
  final fromCatalog =
      catalog?.genres.lookup(trimmed)?.searchKey ??
      catalog?.sorts.lookup(trimmed)?.searchKey;
  if (fromCatalog != null && fromCatalog.isNotEmpty) return fromCatalog;
  return _homeCategoryAliases[trimmed] ?? trimmed;
}

/// 为首页分区计算跨语言（`zhs` / `zht`）稳定的规范键。
///
/// 优先取 `moreUrl` 里的 `genre` / `sort` 查询参数（官网始终使用规范参数值），
/// 缺失时回退到标题的简繁归一化结果；AV 源分区键保持原样。
String canonicalHomeSectionKey(
  HomeSection section, [
  SearchOptionCatalog? catalog,
]) {
  if (javSectionKey(section.title) != null) return section.title;
  final uri = Uri.tryParse(section.moreUrl ?? '');
  final genre = uri?.queryParameters['genre'];
  if (genre != null && genre.trim().isNotEmpty) {
    return canonicalHomeCategoryKey(genre, catalog);
  }
  final sort = uri?.queryParameters['sort'];
  if (sort != null && sort.trim().isNotEmpty) {
    return canonicalHomeCategoryKey(sort, catalog);
  }
  return canonicalHomeCategoryKey(section.title, catalog);
}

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
