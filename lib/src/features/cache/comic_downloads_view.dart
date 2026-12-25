import 'dart:io';
import 'package:flutter/foundation.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_dialog.dart';
import '../../data/local/comic_download_repository.dart';
import '../../data/local/comic_archive.dart';
import '../../data/local/comic_store.dart';
import '../../domain/models/comic.dart';
import '../../domain/models/download.dart';
import '../comics/comic_download_service.dart';
import '../comics/comic_pages.dart' show openComicReader;
import '../shared/app_toast.dart';
import '../shared/press_scale.dart';
import 'cache_cards.dart';
import 'cache_format.dart';
import 'download_layout.dart';

/// 漫画封面的宽高比：竖版，与阅读书架网格（comic_pages.dart 的 .68）一致。
const comicCoverAspectRatio = .68;

/// 下载进度只影响队列。已完成文件的集合发生变化才重新读取封面和目录。
final _completedChapters = Provider<_CompletedChapters>((ref) {
  final records = ref.watch(comicDownloadProvider).records;
  return _CompletedChapters(
    records
        .where((r) => r.status == DownloadStatus.completed)
        .toList(growable: false),
  );
});

class _CompletedChapters {
  const _CompletedChapters(this.records);
  final List<ComicDownloadRecord> records;

  @override
  bool operator ==(Object other) =>
      other is _CompletedChapters && listEquals(records, other.records);
  @override
  int get hashCode => Object.hashAll(records);
}

final _comicStorageProvider = FutureProvider<ComicStorageUsage>((ref) async {
  // 先等封面落盘再扫盘：封面文件是由 _comicCoverFilesProvider 生成/补齐的，
  // 不等它就会把「封面」算成 0 MB，界面上「封面 0 MB」和实际占的对不上。
  final records = ref.watch(_completedChapters).records;
  await ref.watch(_comicCoverFilesProvider.future);
  return computeComicStorage(records);
});

/// 每本书的本地封面路径表。
///
/// 先看约定文件 `<id>.cover.jpg`（缓存时已写好）；老数据没有就走归档抽第一页，
/// 章节型记录则拿已下好的第一张 jpg。全都失败才让卡片回退网络图。
final _comicCoverFilesProvider = FutureProvider<Map<String, String>>((
  ref,
) async {
  final records = ref.watch(_completedChapters).records;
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
        final created = await ComicCacheController.ensureCoverFromArchive(
          id,
          archive,
        );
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
              .where(
                (entity) =>
                    entity is File &&
                    entity.path.toLowerCase().endsWith('.jpg'),
              )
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
  List<ComicDownloadRecord> records,
) async {
  final completed = records
      .where(
        (record) =>
            record.status == DownloadStatus.completed &&
            ((record.localDir?.isNotEmpty ?? false) ||
                (record.archivePath?.isNotEmpty ?? false)),
      )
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
        comicBytes[record.comicId] = (comicBytes[record.comicId] ?? 0) + length;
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

class ComicDownloadsView extends ConsumerStatefulWidget {
  const ComicDownloadsView({super.key, required this.onModeChanged});
  final ValueChanged<bool> onModeChanged;

  @override
  ConsumerState<ComicDownloadsView> createState() => _ComicDownloadsViewState();
}

class _ComicDownloadsViewState extends ConsumerState<ComicDownloadsView>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  var _sort = DownloadGroupSort.defaultOrder;
  DownloadStatus? _filter;

  @override
  void initState() {
    super.initState();
    // 与剧集侧同一组索引：0 = 已缓存、1 = 下载中、2 = 本地媒体。
    _tabs = TabController(length: 3, vsync: this);
    _tabs.addListener(
      () => setState(() {
        if (_tabs.index != 1) _filter = null;
      }),
    );
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  List<ComicChapterGroup> _sortedGroups(List<ComicChapterGroup> groups) {
    final sorted = [...groups];
    switch (_sort) {
      case DownloadGroupSort.defaultOrder:
        break;
      case DownloadGroupSort.recentlyUpdated:
        sorted.sort(
          (a, b) =>
              b.chapters.first.updatedAt.compareTo(a.chapters.first.updatedAt),
        );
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
    final active = records
        .where((r) => r.status != DownloadStatus.completed)
        .toList(growable: false);
    final failed = records
        .where((record) => record.status == DownloadStatus.failed)
        .toList(growable: false);
    final cachedGroups = _sortedGroups([
      for (final group in groups)
        if (group.chapters.any(
          (record) => record.status == DownloadStatus.completed,
        ))
          group,
    ]);
    final visibleActive = active
        .where((r) => _filter == null || r.status == _filter)
        .toList(growable: false);
    final storage = ref.watch(_comicStorageProvider).valueOrNull;
    final measuredCover = storage?.coverBytes ?? 0;
    final cachedChapterCount = cachedGroups.fold<int>(
      0,
      (sum, group) =>
          sum +
          group.chapters
              .where((record) => record.status == DownloadStatus.completed)
              .length,
    );
    final imageBytes = storage?.imageBytes ?? 0;
    final other = storage?.otherBytes ?? 0;
    return DownloadLayout(
      comic: true,
      onModeChanged: widget.onModeChanged,
      tabs: _tabs,
      active: active.length,
      failed: failed.length,
      summary: switch (_tabs.index) {
        1 => l10n.dlChaptersCount(visibleActive.length),
        2 => l10n.read,
        _ =>
          '${l10n.dlChapterCountSummary(cachedChapterCount)}${formatBytes(imageBytes + other + measuredCover)}',
      },
      usage: [
        '${l10n.dlChapterImages} ${formatBytes(imageBytes)}',
        l10n.cacheLegendCover(formatBytes(measuredCover)),
        l10n.cacheLegendOther(formatBytes(other)),
      ],
      sort: _sort,
      onSort: (value) => setState(() => _sort = value),
      filter: _filter,
      onFilter: (value) => setState(() => _filter = value),
      actions: [
        if (_tabs.index == 0)
          CacheAction(
            label: l10n.dlAggregateExplain,
            icon: Symbols.info_rounded,
            onPressed: () => showAppToast(
              context,
              l10n.dlAggregateHint,
              icon: Symbols.info_rounded,
            ),
          ),
        if (_tabs.index == 1 && failed.isNotEmpty) ...[
          CacheAction(
            label: Localizations.localeOf(context).languageCode == 'en'
                ? 'Retry failed (${failed.length})'
                : '重试失败 (${failed.length})',
            icon: Symbols.refresh_rounded,
            onPressed: () {
              for (final record in failed) {
                _retryComicChapter(context, record);
              }
            },
          ),
          CacheAction(
            label: Localizations.localeOf(context).languageCode == 'en'
                ? 'Clear failed'
                : '清理失败',
            icon: Symbols.delete_sweep_rounded,
            onPressed: () async {
              final isEn = Localizations.localeOf(context).languageCode == 'en';
              for (final record in failed) {
                await ComicDownloadStore.instance.remove(record.id);
              }
              if (context.mounted) {
                showAppToast(
                  context,
                  isEn
                      ? 'Cleared ${failed.length} failed item(s)'
                      : '已清理 ${failed.length} 条失败记录',
                  icon: Symbols.check_circle_rounded,
                );
              }
            },
          ),
        ],
      ],
      children: [
        _ComicCachedTab(groups: cachedGroups),
        _ComicActiveTab(
          records: visibleActive,
          sort: _sort,
          reset: _filter == null ? null : () => setState(() => _filter = null),
        ),
        const _ComicLocalMediaTab(),
      ],
    );
  }
}

/// 重试一条失败记录：仓库把状态放回下载中，这里重新拉图并回写结果。
Future<void> _retryComicChapter(
  BuildContext context,
  ComicDownloadRecord record,
) async {
  // 文案在第一个 await 之前取好，后面回调里不再碰 context。
  final l10n = AppLocalizations.of(context)!;
  // 整本缓存的失败记录走归档管线，章节下载管线不认它（会去拉章节目录）。
  if (record.isArchive) {
    try {
      await ProviderScope.containerOf(
        context,
        listen: false,
      ).read(comicCacheProvider.notifier).retryArchive(record);
    } catch (error) {
      if (context.mounted) {
        showAppToast(
          context,
          describeError(error),
          icon: Symbols.error_rounded,
        );
      }
    }
    return;
  }
  final store = ComicDownloadStore.instance;
  final fresh = await store.retry(record.id);
  if (fresh == null || fresh.imageUrls.isEmpty) {
    if (context.mounted) {
      showAppToast(
        context,
        l10n.dlMissingSourceUrl,
        icon: Symbols.error_rounded,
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
  BuildContext context,
  ComicDownloadRecord record,
) async {
  // 文案在第一个 await 之前取好，后面回调里不再碰 context。
  final l10n = AppLocalizations.of(context)!;
  var files = <String>[];
  final resolver = debugChapterFilesResolver;
  ComicArchive? book;
  final archive = record.archivePath;
  if (resolver != null) {
    files = await resolver(record);
  } else if (archive != null && archive.isNotEmpty) {
    try {
      book = await ComicArchive.open(archive);
      files = book.names;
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
    showAppToast(
      context,
      l10n.dlFileGone,
      icon: Symbols.error_rounded,
    );
    return;
  }
  await openComicReader(context, _comicOf(record, files), archive: book);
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
          key: ValueKey(group.comicId),
          coverAspectRatio: comicCoverAspectRatio,
          title: group.title,
          statusLabel: group.hasActive
              ? AppLocalizations.of(context)!.downloading
              : AppLocalizations.of(context)!.dlCompleted,
          bytes: comicBytes[group.comicId] ?? 0,
          count: completed.length,
          countLabel: AppLocalizations.of(
            context,
          )!.dlCompletedChapters(completed.length),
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
  BuildContext context,
  ComicChapterGroup group,
) async {
  // 文案在第一个 await 之前取好，后面回调里不再碰 context。
  final l10n = AppLocalizations.of(context)!;
  final confirmed = await showAppDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(l10n.delete),
      content: Text(l10n.dlDeleteGroupConfirm(group.title)),
      actions: [
        PressScale(
          child: TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.cancel),
          ),
        ),
        PressScale(
          child: FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.delete),
          ),
        ),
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
  BuildContext context,
  ComicDownloadRecord record,
) async {
  final archive = record.archivePath;
  if (archive != null && archive.isNotEmpty) {
    final container = ProviderScope.containerOf(context, listen: false);
    final entries = container.read(comicCacheProvider).valueOrNull ?? const [];
    final entry = entries
        .where((item) => item.id == record.comicId)
        .firstOrNull;
    if (entry != null) {
      await container.read(comicCacheProvider.notifier).delete(entry);
      return;
    }
  }
  await ComicDownloadStore.instance.removeChapter(record.id);
}

/// 章节列表弹层：一本漫画的已下载章节，点一条进阅读器，右侧可删。
Future<void> _showComicChapters(
  BuildContext context,
  ComicChapterGroup group,
) async {
  final hostContext = context;
  // 文案在第一个 await 之前取好，后面回调里不再碰 context。
  final l10n = AppLocalizations.of(hostContext)!;
  await showAppDialog<void>(
    context: hostContext,
    builder: (dialogContext) => AlertDialog(
      title: Text(group.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      content: SizedBox(
        // 弹层宽度按窗口推导，不写死大尺寸（responsive 守卫盯着字面量）。
        width: MediaQuery.sizeOf(dialogContext).width * .6,
        child: Consumer(
          builder: (consumerContext, ref, _) {
            // 弹层里也盯仓库：删除一条后列表立即收缩，不留残影。
            final fresh = ref
                .watch(comicChapterGroupsProvider)
                .where((item) => item.comicId == group.comicId)
                .firstOrNull;
            final chapters = (fresh?.chapters ?? group.chapters)
                .where((record) => record.status == DownloadStatus.completed)
                .toList(growable: false);
            if (chapters.isEmpty) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(l10n.dlNoDownloadedChapters),
              );
            }
            return ListView.separated(
              shrinkWrap: true,
              itemCount: chapters.length,
              separatorBuilder: (_, __) => const Divider(height: 12),
              itemBuilder: (itemContext, index) {
                final record = chapters[index];
                return Row(
                  children: [
                    Expanded(
                      child: PressScale(
                        child: InkWell(
                          onTap: () {
                            Navigator.pop(dialogContext);
                            _openComicChapter(hostContext, record);
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  record.chapterTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: AppDesignTokens.inkOf(itemContext),
                                  ),
                                ),
                                Text(
                                  l10n.dlPagesCount(record.savedCount),
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: AppDesignTokens.inkMutedOf(context),
                                  ),
                                ),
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
                      onTap: () => _confirmDeleteChapter(context, record),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
      actions: [
        PressScale(
          child: TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(l10n.close),
          ),
        ),
      ],
    ),
  );
}

Future<void> _confirmDeleteChapter(
  BuildContext context,
  ComicDownloadRecord record,
) async {
  // 文案在第一个 await 之前取好，后面回调里不再碰 context。
  final l10n = AppLocalizations.of(context)!;
  final confirmed = await showAppDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(l10n.dlDeleteChapter),
      content: Text(
        l10n.dlDeleteRecordConfirm(record.title, record.chapterTitle),
      ),
      actions: [
        PressScale(
          child: TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.cancel),
          ),
        ),
        PressScale(
          child: FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.delete),
          ),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  await _deleteRecord(context, record);
}

class _ComicActiveTab extends StatelessWidget {
  const _ComicActiveTab({
    required this.records,
    required this.sort,
    required this.reset,
  });
  final List<ComicDownloadRecord> records;
  final DownloadGroupSort sort;
  final VoidCallback? reset;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    if (records.isEmpty)
      return CacheEmptyState(
        icon: Symbols.download_done_rounded,
        comic: true,
        title: l.dlNothingCaching,
        hint: l.dlCacheHint,
        reset: reset,
      );
    final sorted = [...records]
      ..sort(
        (a, b) => compareQueued(
          sort,
          a.status,
          b.status,
          a.title,
          b.title,
          a.createdAt,
          b.createdAt,
          a.updatedAt,
          b.updatedAt,
        ),
      );
    return DownloadQueue(
      itemCount: sorted.length,
      itemBuilder: (context, index) {
        final record = sorted[index];
        final failed = record.status == DownloadStatus.failed;
        return DownloadQueueRow(
          key: ValueKey(record.id),
          title: record.title,
          tag: record.pageCount > 0 ? l.dlPagesCount(record.pageCount) : null,
          status: record.status,
          progress: record.pageCount > 0 || record.progress > 0
              ? record.progress
              : null,
          info: [
            record.chapterTitle.isEmpty
                ? l.dlCacheWholeComic
                : record.chapterTitle,
            if (record.pageCount > 0)
              '${record.savedCount}/${record.pageCount}'
            else
              l.dlPagesCount(record.savedCount),
          ].join('  ·  '),
          error: record.error,
          artwork: record.coverUrl.isEmpty
              ? null
              : DownloadArtwork(
                  icon: Symbols.menu_book_rounded,
                  url: record.coverUrl,
                ),
          action: failed
              ? DownloadAction(
                  label: l.dlTryAgain,
                  icon: Symbols.refresh_rounded,
                  onPressed: () => _retryComicChapter(context, record),
                )
              : null,
          onTap: () => _showActiveComicDetail(context, record),
          menu: [
            if (failed)
              (
                label: l.dlTryAgain,
                icon: Symbols.refresh_rounded,
                onTap: () => _retryComicChapter(context, record),
                danger: false,
              ),
            (
              label: l.dlRemoveRecord,
              icon: Symbols.close_rounded,
              onTap: () => ComicDownloadStore.instance.remove(record.id),
              danger: true,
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
  BuildContext context,
  ComicDownloadRecord record,
) async {
  // 文案在第一个 await 之前取好，后面回调里不再碰 context。
  final l10n = AppLocalizations.of(context)!;
  final label = record.chapterTitle.isEmpty
      ? l10n.dlCacheWholeComic
      : record.chapterTitle;
  final pages = record.pageCount > 0
      ? l10n.dlPagesProgress(record.savedCount, record.pageCount)
      : l10n.dlPagesCount(record.savedCount);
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
          Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppDesignTokens.inkOf(context),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            status,
            style: TextStyle(
              fontSize: 12,
              color: AppDesignTokens.inkMutedOf(context),
            ),
          ),
        ],
      ),
      actions: [
        PressScale(
          child: TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(l10n.close),
          ),
        ),
        PressScale(
          child: FilledButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              _confirmDeleteChapter(context, record);
            },
            child: Text(l10n.delete),
          ),
        ),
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
