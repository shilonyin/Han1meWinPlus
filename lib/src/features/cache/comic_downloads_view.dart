import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_dialog.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../core/decode_size.dart';
import '../../data/local/comic_download_repository.dart';
import '../../data/local/comic_store.dart';
import '../../domain/models/comic.dart';
import '../../domain/models/download.dart';
import '../comics/comic_download_service.dart';
import '../comics/comic_pages.dart' show openComicReader;
import '../settings/settings_controller.dart';
import '../shared/app_image_cache.dart';
import '../shared/press_scale.dart';
import 'cache_cards.dart';
import 'cache_format.dart';
import 'cache_page.dart';

/// 参考实现式「剧集 / 阅读」分段：选中项实心胶囊，未选中透明。
class ComicModeSwitch extends StatelessWidget {
  const ComicModeSwitch({
    super.key,
    required this.comicMode,
    required this.onChanged,
  });

  final bool comicMode;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Padding(
        // 外层已按主页留白 gutterFor 包裹，这里不再叠加，保证与下方各行左缘对齐。
        padding: EdgeInsets.zero,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _pill(context, AppLocalizations.of(context)!.dlTypeSeries, !comicMode, () => onChanged(false),
                Symbols.video_library_rounded),
            SizedBox(width: 8),
            _pill(context, AppLocalizations.of(context)!.read, comicMode, () => onChanged(true),
                Symbols.menu_book_rounded),
          ],
        ),
      ),
    );
  }

  Widget _pill(BuildContext context, String label, bool selected,
      VoidCallback onTap, IconData icon) {
    return PressScale(
      feedbackRadius: AppRadius.all(AppRadius.pill),
      // 页签条挂在 Scaffold body 的 Row 里，水波纹层自己带 Material。
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: AppRadius.all(AppRadius.pill),
          onTap: onTap,
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              color: selected
                  ? AppDesignTokens.accentDeep
                  : AppDesignTokens.surfaceOf(context),
              borderRadius: AppRadius.all(AppRadius.pill),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon,
                    size: 16,
                    color: selected
                        ? Colors.white
                        : AppDesignTokens.inkMutedOf(context)),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: selected
                        ? Colors.white
                        : AppDesignTokens.inkOf(context),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 漫画封面的宽高比：竖版，与阅读书架网格（comic_pages.dart 的 .68）一致。
const comicCoverAspectRatio = .68;

/// 阅读侧的章节占用：扫已下载章节的落盘文件实测，不拿页数乘经验值估。
///
/// 记录变化（下载完成 / 删除）时重扫；目录 list 开销小，进度回写期间
/// 多扫几次可接受，不为它造缓存键。comicBytes 按漫画累加，行卡副行
/// 「N 个内容 · X MB」与存储卡共用这一份实测，两处不会各算各的。
final _comicStorageProvider =
    FutureProvider<ComicStorageUsage>((ref) async {
  // 先等封面落盘再扫盘：封面文件是由 _comicCoverFilesProvider 生成/补齐的，
  // 不等它就会把「封面」算成 0 MB，界面上「封面 0 MB」和实际占的对不上。
  await ref.watch(_comicCoverFilesProvider.future);
  final records = ref.watch(comicDownloadProvider).records;
  return computeComicStorage(records);
});

/// 一次扫盘的结果：总量两档 + 按漫画累加的 jpg 体积（行卡副行用）。
/// 每本书的本地封面路径表。
///
/// 先看约定文件 `<id>.cover.jpg`（缓存时已写好）；老数据没有就走归档抽第一页，
/// 章节型记录则拿已下好的第一张 jpg。全都失败才让卡片回退网络图。
final _comicCoverFilesProvider = FutureProvider<Map<String, String>>((ref) async {
  final records = ref.watch(comicDownloadProvider).records;
  final result = <String, String>{};
  final seen = <String>{};
  for (final record in records) {
    if (record.status != DownloadStatus.completed) continue;
    final id = record.comicId;
    if (!seen.add(id)) continue;
    try {
      final file = await comicCoverFile(id);
      if (await file.exists() && await file.length() > 0) {
        result[id] = file.path;
        continue;
      }
      final archive = record.archivePath;
      if (archive != null && archive.isNotEmpty) {
        final created =
            await ComicCacheController.ensureCoverFromArchive(id, archive);
        if (created != null) result[id] = created.path;
        continue;
      }
      // 章节型缓存：用已下好的第一页当封面（阅读器里「下载本章」的那类）。
      final dirPath = record.localDir;
      if (dirPath != null && dirPath.isNotEmpty) {
        final dir = Directory(dirPath);
        if (await dir.exists()) {
          final jpgs = await dir
              .list()
              .where((entity) =>
                  entity is File && entity.path.toLowerCase().endsWith('.jpg'))
              .cast<File>()
              .toList();
          if (jpgs.isNotEmpty) {
            jpgs.sort((a, b) => a.path.compareTo(b.path));
            await file.parent.create(recursive: true);
            await jpgs.first.copy(file.path);
            result[id] = file.path;
          }
        }
      }
    } catch (_) {}
  }
  return result;
});

typedef ComicStorageUsage = ({
  int imageBytes,
  int otherBytes,
  int coverBytes,
  Map<String, int> comicBytes,
});

/// 扫已下载章节的落盘文件实测占用。抽成公开纯函数：widget 测试的 fake-async
/// _zone 里真实目录 IO 不会被 pump，直接对函数做真实异步单测更稳。
Future<ComicStorageUsage> computeComicStorage(
    List<ComicDownloadRecord> records) async {
  final completed = records
      .where((record) =>
          record.status == DownloadStatus.completed &&
          ((record.localDir?.isNotEmpty ?? false) ||
              (record.archivePath?.isNotEmpty ?? false)))
      .toList(growable: false);
  var imageBytes = 0;
  var otherBytes = 0;
  var coverBytes = 0;
  final comicBytes = <String, int>{};
  // 封面单独一档：它是 `<id>.cover.jpg`，不属于章节正片，别混进「章节图片」。
  final seenComics = <String>{};
  for (final record in completed) {
    if (!seenComics.add(record.comicId)) continue;
    try {
      final file = await comicCoverFile(record.comicId);
      if (await file.exists()) coverBytes += await file.length();
    } catch (_) {}
  }
  for (final record in completed) {
    try {
      final archive = record.archivePath;
      if (archive != null && archive.isNotEmpty) {
        // 归档条目：整本 zip 的体积就是章节图片占用，与章节目录同一口径累加。
        final file = File(archive);
        if (!await file.exists()) continue;
        final length = await file.length();
        imageBytes += length;
        comicBytes[record.comicId] =
            (comicBytes[record.comicId] ?? 0) + length;
        continue;
      }
      final dir = Directory(record.localDir!);
      if (!await dir.exists()) continue;
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final length = await entity.length();
        if (entity.path.toLowerCase().endsWith('.jpg')) {
          imageBytes += length;
          comicBytes[record.comicId] =
              (comicBytes[record.comicId] ?? 0) + length;
        } else {
          otherBytes += length;
        }
      }
    } catch (_) {}
  }
  return (
    imageBytes: imageBytes,
    otherBytes: otherBytes,
    coverBytes: coverBytes,
    comicBytes: comicBytes,
  );
}

/// 「阅读」分区：版式与「剧集」页完全同一套 —— 三状态页签 + 下载文件夹卡 +
/// 存储占用卡 + 汇总行 + 双列行卡网格。
///
/// 之前这里是「下载中 / 已下载」两块纵向大卡片，切「剧集 / 阅读」时整个页面
/// 结构都变了；现在两侧共用 cache_page 里的公共组件，只有数据源不同。
class ComicDownloadsView extends ConsumerStatefulWidget {
  const ComicDownloadsView({super.key});

  @override
  ConsumerState<ComicDownloadsView> createState() => _ComicDownloadsViewState();
}

class _ComicDownloadsViewState extends ConsumerState<ComicDownloadsView>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  var _sort = DownloadGroupSort.defaultOrder;
  var _filter = '';

  @override
  void initState() {
    super.initState();
    // 与剧集侧同一组索引：0 = 已缓存、1 = 下载中、2 = 本地媒体。
    _tabs = TabController(length: 3, vsync: this);
    _tabs.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  bool _isActive(ComicDownloadRecord record) =>
      record.status == DownloadStatus.downloading ||
      record.status == DownloadStatus.queued ||
      record.status == DownloadStatus.paused;

  bool _matchesFilter(ComicDownloadRecord record) =>
      _filter.isEmpty || record.status.name == _filter;

  List<ComicChapterGroup> _sortedGroups(List<ComicChapterGroup> groups) {
    final sorted = [...groups];
    switch (_sort) {
      case DownloadGroupSort.defaultOrder:
        break;
      case DownloadGroupSort.recentlyUpdated:
        sorted.sort((a, b) =>
            b.chapters.first.updatedAt.compareTo(a.chapters.first.updatedAt));
      case DownloadGroupSort.name:
        sorted.sort((a, b) => a.title.compareTo(b.title));
    }
    return sorted;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final records = ref.watch(comicDownloadProvider).records;
    final groups = ref.watch(comicChapterGroupsProvider);
    final active = records.where(_isActive).toList(growable: false);
    final failed = records
        .where((record) => record.status == DownloadStatus.failed)
        .toList(growable: false);
    final cachedGroups = _sortedGroups([
      for (final group in groups)
        if (group.chapters.any((record) =>
            record.status == DownloadStatus.completed &&
            _matchesFilter(record)))
          group,
    ]);
    final visibleActive =
        active.where(_matchesFilter).toList(growable: false);
    final storage = ref.watch(_comicStorageProvider).valueOrNull;
    // 封面优先用本地文件（缓存时已落盘）；仍走网络的那些按每本约 80 KB 估，
    // 免得「封面 0 MB」与实际占用对不上。
    final measuredCover = storage?.coverBytes ?? 0;
    final localCoverCount = ref
            .watch(_comicCoverFilesProvider)
            .valueOrNull
            ?.length ??
        0;
    final coverBytes =
        measuredCover + (groups.length - localCoverCount).clamp(0, 1 << 30) * 80 * 1024;
    // 汇总数的是章节不是漫画：一本漫画聚成一张卡，但条数口径与剧集侧
    // 「每集一条」对齐，按组内已完成章节累加，拿组数当章节数会越聚越少。
    final cachedChapterCount = cachedGroups.fold<int>(
        0,
        (sum, group) =>
            sum +
            group.chapters
                .where((record) => record.status == DownloadStatus.completed)
                .length);
    return Column(
      children: [
        SizedBox(
          height: 44,
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Padding(
              padding: EdgeInsets.symmetric(
                  horizontal: AppResponsive.gutterFor(
                      MediaQuery.sizeOf(context).width)),
              child: TabBar(
                controller: _tabs,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                indicatorColor: AppDesignTokens.accentDeep,
                indicatorWeight: 3,
                indicatorSize: TabBarIndicatorSize.label,
                dividerColor: Colors.transparent,
                labelColor: AppDesignTokens.accentDeep,
                unselectedLabelColor: AppDesignTokens.inkSubtleOf(context),
                labelStyle:
                    const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                unselectedLabelStyle:
                    TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
                labelPadding: const EdgeInsets.symmetric(horizontal: 12),
                overlayColor:
                    WidgetStatePropertyAll(Colors.transparent),
                tabs: [
                  Tab(text: AppLocalizations.of(context)!.cachedDownloads),
                  Tab(
                      text: active.isEmpty
                          ? AppLocalizations.of(context)!.downloading
                          : l10n.cacheDownloadingCount(active.length)),
                  Tab(text: AppLocalizations.of(context)!.dlLocalMedia),
                ],
              ),
            ),
          ),
        ),
        // 顶部信息区在 TabBarView 外面：三个页签共用，切页签不整块消失。
        _ComicFolderCard(),
        CacheStorageBar(
          primaryLabel: AppLocalizations.of(context)!.dlChapterImages,
          primaryBytes: storage?.imageBytes ?? 0,
          coverBytes: coverBytes,
        ),
        if (failed.isNotEmpty) _ComicFailedSection(records: failed),
        CacheToolbar(
          // 汇总口径与剧集侧一致：条数 × 体积。章节记录不存字节数，
          // 下载中一档没有落盘量可算，只报条数；已缓存报实测占用。
          summary: _tabs.index == 1
              ? l10n.dlChaptersCount(visibleActive.length)
              : '${AppLocalizations.of(context)!.dlChapterCountSummary(cachedChapterCount)}'
                  '${formatBytes((storage?.imageBytes ?? 0) + (storage?.otherBytes ?? 0) + coverBytes)}',
          sort: _sort,
          onSortChanged: (value) => setState(() => _sort = value),
          onManageGroups: () => ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(AppLocalizations.of(context)!.dlAggregateHint)),
          ),
          manageTooltip: AppLocalizations.of(context)!.dlAggregateExplain,
          actions: const [],
          filter: _filter,
          onFilterChanged: (value) => setState(() => _filter = value),
          filterEntries: [
            (label: l10n.all, value: ''),
            for (final status in const [
              DownloadStatus.completed,
              DownloadStatus.downloading,
              DownloadStatus.paused,
              DownloadStatus.failed,
            ])
              (label: taskStatusLabel(l10n, status), value: status.name),
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: _tabs,
            children: [
              _ComicCachedTab(groups: cachedGroups),
              _ComicActiveTab(records: visibleActive),
              const _ComicLocalMediaTab(),
            ],
          ),
        ),
      ],
    );
  }
}

/// 阅读侧的下载目录卡：显示当前生效的根目录，「更改文件夹」真的换落点。
///
/// 与剧集侧同一行为：换目录只影响之后的下载，不搬已有文件；旧章节的
/// localDir 仍指向旧目录、照常可读，仓库扫盘同时覆盖默认落点与新目录。
class _ComicFolderCard extends ConsumerWidget {
  const _ComicFolderCard();

  Future<void> _pick(BuildContext context, WidgetRef ref) async {
    // 文案在第一个 await 之前取好，后面回调里不再碰 context。
    final l10n = AppLocalizations.of(context)!;
    final selected = await FilePicker.platform.getDirectoryPath(
      dialogTitle: l10n.dlChooseFolder,
    );
    if (selected == null || selected.isEmpty) return;
    await ref.read(settingsProvider.notifier).saveChanges(
          (current) => current.copyWith(comicDownloadPath: selected),
        );
    await ComicDownloadStore.instance.rescan();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 盯设置：换目录后卡片路径立即跟着变，不等下一次重建。
    ref.watch(settingsProvider);
    return FutureBuilder<Directory>(
      future: ComicDownloadService.instance.rootDir(),
      builder: (context, snapshot) {
        final dir = snapshot.data?.path ?? AppLocalizations.of(context)!.dlReading;
        return DownloadFolderCard(
          pathOverride: dir,
          onPick: () => _pick(context, ref),
        );
      },
    );
  }
}

/// 失败章节分组：版式与剧集侧的「失败 (N)」一致。
class _ComicFailedSection extends StatelessWidget {
  const _ComicFailedSection({required this.records});

  final List<ComicDownloadRecord> records;

  @override
  Widget build(BuildContext context) {
    final ink = AppDesignTokens.inkOf(context);
    final l10n = AppLocalizations.of(context)!;
    final muted = AppDesignTokens.inkMutedOf(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.fromLTRB(24, 12, 16, 12),
      decoration: BoxDecoration(
        color: AppDesignTokens.surfaceOf(context),
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.cacheFailedCountLabel(records.length),
              style: TextStyle(
                  fontSize: 13, fontWeight: FontWeight.w700, color: ink)),
          const SizedBox(height: 8),
          for (final record in records) ...[
            Row(
              children: [
                _ComicThumb(coverUrl: record.coverUrl),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(record.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: ink)),
                      Text(
                        record.error ?? AppLocalizations.of(context)!.comicDownloadFailed,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: muted),
                      ),
                    ],
                  ),
                ),
                PressScale(child: TextButton(
                  onPressed: () => _retryComicChapter(context, record),
                  child: Text(AppLocalizations.of(context)!.dlTryAgain),
                )),
                PressScale(child: IconButton(
                  tooltip: AppLocalizations.of(context)!.dlRemoveRecord,
                  onPressed: () =>
                      ComicDownloadStore.instance.remove(record.id),
                  icon: const Icon(Symbols.close_rounded, size: 16),
                )),
              ],
            ),
            if (record != records.last) const Divider(height: 12),
          ],
        ],
      ),
    );
  }
}

/// 重试一条失败记录：仓库把状态放回下载中，这里重新拉图并回写结果。
Future<void> _retryComicChapter(
    BuildContext context, ComicDownloadRecord record) async {
      // 文案在第一个 await 之前取好，后面回调里不再碰 context。
      final l10n = AppLocalizations.of(context)!;
  // 整本缓存的失败记录走归档管线，章节下载管线不认它（会去拉章节目录）。
  if (record.isArchive) {
    try {
      await ProviderScope.containerOf(context, listen: false)
          .read(comicCacheProvider.notifier)
          .retryArchive(record);
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(describeError(error))));
      }
    }
    return;
  }
  final store = ComicDownloadStore.instance;
  final fresh = await store.retry(record.id);
  if (fresh == null || fresh.imageUrls.isEmpty) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.dlMissingSourceUrl)),
      );
    }
    return;
  }
  final result = await ComicDownloadService.instance.downloadChapter(
    _comicOf(fresh, fresh.imageUrls),
    onProgress: (done, total) => store.progress(fresh.id, done, total),
  );
  if (result.ok) {
    await store.complete(fresh.id, result.savedCount, result.directory ?? '');
  } else {
    await store.fail(fresh.id, result.error ?? l10n.comicDownloadFailed);
  }
}

ComicDetail _comicOf(ComicDownloadRecord record, List<String> urls) =>
    ComicDetail(
      id: record.comicId,
      title: record.title,
      coverUrl: record.coverUrl,
      pageCount: urls.length,
      tags: const [],
      imageUrls: urls,
      currentChapterId: record.chapterId,
    );

/// 打开一个已下载章节：读本地 jpg 排序后交给阅读器。
/// 测试注入口：替换「从记录解析本地图片路径」这一步。
///
/// widget 测试的假异步区不跑真实磁盘 IO，点击后的 `dir.exists()` 会永远挂着，
/// 没法验证「点了到底进没进阅读器」。生产恒为 null。
@visibleForTesting
Future<List<String>> Function(ComicDownloadRecord record)?
    debugChapterFilesResolver;

Future<void> _openComicChapter(
    BuildContext context, ComicDownloadRecord record) async {
      // 文案在第一个 await 之前取好，后面回调里不再碰 context。
      final l10n = AppLocalizations.of(context)!;
  var files = <String>[];
  final resolver = debugChapterFilesResolver;
  final archive = record.archivePath;
  if (resolver != null) {
    files = await resolver(record);
  } else if (archive != null && archive.isNotEmpty) {
    // 归档条目：解压到临时目录再进阅读器，与书架打开缓存同一条路径。
    try {
      files = await ComicCacheController.extractEntry(ComicCacheEntry(
        id: record.comicId,
        title: record.title,
        coverUrl: record.coverUrl,
        archivePath: archive,
        pageCount: record.pageCount,
        category: l10n.defaultValue,
      ));
    } catch (_) {
      files = const [];
    }
  } else {
    final dir = Directory(record.localDir ?? '');
    if (await dir.exists()) {
      await for (final entity in dir.list()) {
        if (entity is File && entity.path.toLowerCase().endsWith('.jpg')) {
          files.add(entity.path);
        }
      }
    }
    files.sort();
  }
  if (!context.mounted) return;
  if (files.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(l10n.dlFileGone)),
    );
    return;
  }
  await openComicReader(context, _comicOf(record, files));
}

/// 行卡左侧封面：84×48、圆角 sm，与剧集侧 _RowThumb 同一尺寸。
class _ComicThumb extends StatelessWidget {
  const _ComicThumb({required this.coverUrl});

  final String coverUrl;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(AppRadius.sm),
    child: SizedBox(
      width: 84,
      height: 48,
      child: coverUrl.isEmpty
          ? ColoredBox(
              color: AppDesignTokens.fieldFillOf(context),
              child: Icon(
                Symbols.menu_book_rounded,
                size: 22,
                color: AppDesignTokens.inkMutedOf(context),
              ),
            )
          : AppCachedNetworkImage(
              imageUrl: coverUrl,
              fit: BoxFit.cover,
              // 行卡左侧封面写死 84 宽，不随窗口变。
              // 不给的话退回 1280 的兜底档，超采样 12.2 倍。
              memCacheWidth: DecodeSize.forCard(
                84,
                MediaQuery.devicePixelRatioOf(context),
              ),
              errorWidget: (_, __, ___) => ColoredBox(
                color: AppDesignTokens.fieldFillOf(context),
                child: Icon(
                  Symbols.menu_book_rounded,
                  size: 22,
                  color: AppDesignTokens.inkMutedOf(context),
                ),
              ),
            ),
    ),
  );
}

class _ComicRowAction extends StatelessWidget {
  const _ComicRowAction({
    required this.tooltip,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => PressScale(
    child: IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      iconSize: 20,
      onPressed: onTap,
      icon: Icon(icon, color: color),
    ),
  );
}

/// 「已缓存」页签：按漫画聚成封面网格卡，点开进章节列表。
class _ComicCachedTab extends ConsumerWidget {
  const _ComicCachedTab({required this.groups});

  final List<ComicChapterGroup> groups;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final comicBytes =
        ref.watch(_comicStorageProvider).valueOrNull?.comicBytes ?? const {};
    final coverFiles =
        ref.watch(_comicCoverFilesProvider).valueOrNull ?? const {};
    if (groups.isEmpty) {
      return CacheEmptyState(
        icon: Symbols.menu_book_rounded,
        title: AppLocalizations.of(context)!.dlNoCachedChapters,
        hint: AppLocalizations.of(context)!.dlCacheHint,
      );
    }
    return CacheCoverGrid(
      coverAspectRatio: comicCoverAspectRatio,
      minCardWidth: 150,
      maxColumns: 8,
      itemCount: groups.length,
      itemBuilder: (context, index) {
        final group = groups[index];
        final completed = group.chapters
            .where((record) => record.status == DownloadStatus.completed)
            .toList(growable: false);
        // 只有一章就别再绕一层弹层：点封面直接进阅读器；
        // 多章才先弹章节列表让用户挑。
        void open() => completed.length == 1
            ? _openComicChapter(context, completed.first)
            : _showComicChapters(context, group);
        // 已缓存的书优先用本地封面：源站封面断网/挂了也照样看得出是哪本。
        final coverPath = coverFiles[group.comicId];
        return CacheGridCard(
          cover: coverPath == null
              ? null
              : CoverImage(image: FileImage(File(coverPath))),
          networkCoverUrl: coverPath == null ? group.coverUrl : null,
          fallbackIcon: Symbols.menu_book_rounded,
          coverAspectRatio: comicCoverAspectRatio,
          title: group.title,
          statusLabel: group.hasActive ? AppLocalizations.of(context)!.downloading : AppLocalizations.of(context)!.dlCompleted,
          bytes: comicBytes[group.comicId] ?? 0,
          count: completed.length,
          countLabel: AppLocalizations.of(context)!.dlCompletedChapters(completed.length),
          onTap: open,
          menu: [
            (
              label: AppLocalizations.of(context)!.dlStartReading,
              icon: Symbols.menu_book_rounded,
              onTap: open,
              danger: false,
            ),
            (
              label: AppLocalizations.of(context)!.dlOnlineDetail,
              icon: Symbols.open_in_new_rounded,
              onTap: () => context.push('/comics/${group.comicId}'),
              danger: false,
            ),
            (
              label: AppLocalizations.of(context)!.delete,
              icon: Symbols.delete_rounded,
              onTap: () => _confirmDeleteComic(context, group),
              danger: true,
            ),
          ],
        );
      },
    );
  }
}

/// 删除整本漫画的已下载章节：逐章清掉本地文件与记录，先弹确认。
Future<void> _confirmDeleteComic(
    BuildContext context, ComicChapterGroup group) async {
      // 文案在第一个 await 之前取好，后面回调里不再碰 context。
      final l10n = AppLocalizations.of(context)!;
  final confirmed = await showAppDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(l10n.delete),
      content: Text(l10n.dlDeleteGroupConfirm(group.title)),
      actions: [
        PressScale(child: TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: Text(l10n.cancel),
        )),
        PressScale(child: FilledButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: Text(l10n.delete),
        )),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  for (final record in group.chapters) {
    await _deleteRecord(context, record);
  }
}

/// 删除统一入口：归档条目走 ComicCacheController.delete（级联清桥接记录、
/// 书架状态与 comic_cache.json）；章节条目直接走仓库。只删仓库一侧会让
/// 书架和归档清单留着残影，两边状态各走各的。
Future<void> _deleteRecord(
    BuildContext context, ComicDownloadRecord record) async {
  final archive = record.archivePath;
  if (archive != null && archive.isNotEmpty) {
    final container = ProviderScope.containerOf(context, listen: false);
    final entries = container.read(comicCacheProvider).valueOrNull ?? const [];
    final entry =
        entries.where((item) => item.id == record.comicId).firstOrNull;
    if (entry != null) {
      await container.read(comicCacheProvider.notifier).delete(entry);
      return;
    }
  }
  await ComicDownloadStore.instance.removeChapter(record.id);
}

/// 章节列表弹层：一本漫画的已下载章节，点一条进阅读器，右侧可删。
Future<void> _showComicChapters(
    BuildContext context, ComicChapterGroup group) async {
      // 文案在第一个 await 之前取好，后面回调里不再碰 context。
      final l10n = AppLocalizations.of(context)!;
  await showAppDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(group.title,
          maxLines: 1, overflow: TextOverflow.ellipsis),
      content: SizedBox(
        // 弹层宽度按窗口推导，不写死大尺寸（responsive 守卫盯着字面量）。
        width: MediaQuery.sizeOf(context).width * .6,
        child: Consumer(
          builder: (context, ref, _) {
            // 弹层里也盯仓库：删除一条后列表立即收缩，不留残影。
            final fresh = ref
                .watch(comicChapterGroupsProvider)
                .where((item) => item.comicId == group.comicId)
                .firstOrNull;
            final chapters = (fresh?.chapters ?? group.chapters)
                .where((record) =>
                    record.status == DownloadStatus.completed)
                .toList(growable: false);
            if (chapters.isEmpty) {
              return Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(l10n.dlNoDownloadedChapters),
              );
            }
            return ListView.separated(
              shrinkWrap: true,
              itemCount: chapters.length,
              separatorBuilder: (_, __) => const Divider(height: 12),
              itemBuilder: (context, index) {
                final record = chapters[index];
                return Row(
                  children: [
                    Expanded(
                      child: PressScale(
                        child: InkWell(
                          onTap: () {
                            Navigator.pop(dialogContext);
                            _openComicChapter(context, record);
                          },
                          child: Padding(
                            padding:
                                const EdgeInsets.symmetric(vertical: 6),
                            child: Column(
                              crossAxisAlignment:
                                  CrossAxisAlignment.start,
                              children: [
                                Text(record.chapterTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: AppDesignTokens.inkOf(
                                            context))),
                                Text(l10n.dlPagesCount(record.savedCount),
                                    style: TextStyle(
                                        fontSize: 11,
                                        color: AppDesignTokens
                                            .inkMutedOf(context))),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    _ComicRowAction(
                      tooltip: l10n.dlDeleteChapter,
                      icon: Symbols.delete_outline_rounded,
                      color: AppDesignTokens.inkSubtleOf(context),
                      onTap: () =>
                          _confirmDeleteChapter(context, record),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
      actions: [
        PressScale(child: TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: Text(l10n.close),
        )),
      ],
    ),
  );
}

Future<void> _confirmDeleteChapter(
    BuildContext context, ComicDownloadRecord record) async {
      // 文案在第一个 await 之前取好，后面回调里不再碰 context。
      final l10n = AppLocalizations.of(context)!;
  final confirmed = await showAppDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(l10n.dlDeleteChapter),
      content: Text(l10n.dlDeleteRecordConfirm(record.title, record.chapterTitle)),
      actions: [
        PressScale(child: TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: Text(l10n.cancel),
        )),
        PressScale(child: FilledButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: Text(l10n.delete),
        )),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  await _deleteRecord(context, record);
}

/// 「下载中」页签：进行中的章节按单条行卡列出，附进度条。
class _ComicActiveTab extends StatelessWidget {
  const _ComicActiveTab({required this.records});

  final List<ComicDownloadRecord> records;

  @override
  Widget build(BuildContext context) {
    if (records.isEmpty) {
      return CacheEmptyState(
        icon: Symbols.download_done_rounded,
        title: AppLocalizations.of(context)!.dlNothingCaching,
        hint: AppLocalizations.of(context)!.dlCacheHint,
      );
    }
    final sorted = [...records]
      ..sort((a, b) {
        int rank(ComicDownloadRecord record) => switch (record.status) {
          DownloadStatus.downloading => 0,
          DownloadStatus.queued => 1,
          DownloadStatus.paused => 2,
          _ => 3,
        };
        final byRank = rank(a).compareTo(rank(b));
        return byRank != 0 ? byRank : b.createdAt.compareTo(a.createdAt);
      });
    return CacheCoverGrid(
      coverAspectRatio: comicCoverAspectRatio,
      minCardWidth: 150,
      maxColumns: 8,
      itemCount: sorted.length,
      itemBuilder: (context, index) {
        final l10n = AppLocalizations.of(context)!;
        final record = sorted[index];
        final downloading = record.status == DownloadStatus.downloading;
        return CacheGridCard(
          networkCoverUrl: record.coverUrl,
          fallbackIcon: Symbols.menu_book_rounded,
          coverAspectRatio: comicCoverAspectRatio,
          title: record.title,
          statusLabel: taskStatusLabel(l10n, record.status),
          count: 1,
          // 漫画没有「集」的概念：信息条报页数，没拿到页数时说整本。
          countLabel:
              record.pageCount > 0 ? l10n.dlPagesCount(record.pageCount) : AppLocalizations.of(context)!.dlCacheWholeComic,
          progress: downloading ? record.progress : null,
          // 与「已缓存」同一套交互：点击进详情弹窗（标题 + 整本缓存 + 页数 + 删除 + 关闭）。
          // 还没下完的条目没有本地文件可读，弹窗里如实报进度，不冒充能打开。
          onTap: () => _showActiveComicDetail(context, record),
          menu: [
            (
              label: AppLocalizations.of(context)!.dlRemoveRecord,
              icon: Symbols.close_rounded,
              onTap: () => ComicDownloadStore.instance.remove(record.id),
              danger: false,
            ),
          ],
        );
      },
    );
  }
}

/// 进行中条目的详情弹窗：标题 + 「整本缓存」/章节名 + 页数进度 + 删除 + 关闭。
///
/// 版式与「已缓存」的章节弹窗同构（同一套确认与删除入口），
/// 差别只在内容：未缓存完没有可读的本地文件，这里报进度而不是列章节。
Future<void> _showActiveComicDetail(
    BuildContext context, ComicDownloadRecord record) async {
      // 文案在第一个 await 之前取好，后面回调里不再碰 context。
      final l10n = AppLocalizations.of(context)!;
  final label = record.chapterTitle.isEmpty ? l10n.dlCacheWholeComic : record.chapterTitle;
  final pages = record.pageCount > 0
      ? l10n.dlPagesProgress(record.savedCount, record.pageCount)
      : '${record.savedCount} 页';
  final status = switch (record.status) {
    DownloadStatus.failed => record.error ?? l10n.dlCacheFailed,
    DownloadStatus.paused => l10n.dlPausedPages(pages),
    _ => l10n.dlCachingPages(pages),
  };
  await showAppDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(record.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppDesignTokens.inkOf(context))),
          const SizedBox(height: 4),
          Text(status,
              style: TextStyle(
                  fontSize: 12, color: AppDesignTokens.inkMutedOf(context))),
        ],
      ),
      actions: [
        PressScale(child: TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: Text(l10n.close),
        )),
        PressScale(child: FilledButton(
          onPressed: () {
            Navigator.pop(dialogContext);
            _confirmDeleteChapter(context, record);
          },
          child: Text(l10n.delete),
        )),
      ],
    ),
  );
}

/// 「本地媒体」页签：阅读侧暂无本地漫画库扫描，保持同构空状态并给出落点。
class _ComicLocalMediaTab extends StatelessWidget {
  const _ComicLocalMediaTab();

  @override
  Widget build(BuildContext context) {
    return CacheEmptyState(
      icon: Symbols.menu_book_rounded,
      title: AppLocalizations.of(context)!.dlNoLocalComics,
      hint: AppLocalizations.of(context)!.dlNoLocalComicsHint,
    );
  }
}