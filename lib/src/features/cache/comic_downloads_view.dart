import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_radius.dart';
import '../../data/local/comic_download_repository.dart';
import '../../domain/models/comic.dart';
import '../../domain/models/download.dart';
import '../comics/comic_download_service.dart';
import '../comics/comic_pages.dart' show openComicReader;
import '../shared/app_image_cache.dart';
import '../shared/press_scale.dart';

/// Weebox 式「剧集 / 阅读」分段：选中项实心胶囊，未选中透明。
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
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _pill(context, '剧集', !comicMode, () => onChanged(false),
                Symbols.video_library_rounded),
            const SizedBox(width: 8),
            _pill(context, '阅读', comicMode, () => onChanged(true),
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
    );
  }
}

/// 漫画下载分区：下载中 / 已下载 / 失败三组，交互与视频失败区一致。
class ComicDownloadsView extends ConsumerWidget {
  const ComicDownloadsView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(comicDownloadProvider);
    final records = ComicDownloadStore.instance.records;
    final active = records
        .where((item) =>
            item.status == DownloadStatus.downloading ||
            item.status == DownloadStatus.queued ||
            item.status == DownloadStatus.paused)
        .toList(growable: false);
    final completed = records
        .where((item) => item.status == DownloadStatus.completed)
        .toList(growable: false);
    final failed = records
        .where((item) => item.status == DownloadStatus.failed)
        .toList(growable: false);
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
      children: [
        const _ComicFolderCard(),
        // 两个区域常驻：即使 0 条也要让用户看到「下载中 / 已下载」的落点，
        // 与 Weebox 的分区结构一致；失败组只在真的有失败时出现。
        _ComicSection(
          title: '下载中 (${active.length})',
          records: active,
          emptyHint: records.isEmpty
              ? '还没有漫画下载记录，在阅读器里点「缓存」下载章节'
              : '暂无下载中的章节',
        ),
        _ComicSection(
          title: '已下载 (${completed.length})',
          records: completed,
          emptyHint: '暂无已下载章节',
        ),
        if (failed.isNotEmpty)
          _ComicSection(title: '失败 (${failed.length})', records: failed),
      ],
    );
  }
}

class _ComicFolderCard extends StatelessWidget {
  const _ComicFolderCard();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Directory>(
      future: getApplicationSupportDirectory(),
      builder: (context, snapshot) {
        final dir = snapshot.data == null
            ? '读取中…'
            : p.join(snapshot.data!.path, 'comic_downloads');
        return Container(
          margin: const EdgeInsets.fromLTRB(0, 0, 0, 12),
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
          decoration: BoxDecoration(
            color: AppDesignTokens.surfaceOf(context),
            borderRadius: BorderRadius.circular(AppRadius.lg),
          ),
          child: Row(
            children: [
              Icon(Symbols.folder_rounded,
                  size: 20, color: AppDesignTokens.inkMutedOf(context)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('下载文件夹',
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppDesignTokens.inkOf(context))),
                    const SizedBox(height: 2),
                    Text(dir,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 11,
                            color: AppDesignTokens.inkMutedOf(context))),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ComicSection extends StatelessWidget {
  const _ComicSection({
    required this.title,
    required this.records,
    this.emptyHint,
  });

  final String title;
  final List<ComicDownloadRecord> records;
  final String? emptyHint;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(24, 14, 16, 14),
      decoration: BoxDecoration(
        color: AppDesignTokens.surfaceOf(context),
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppDesignTokens.inkOf(context))),
          const SizedBox(height: 8),
          if (records.isEmpty && emptyHint != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(emptyHint!,
                  style: TextStyle(
                      fontSize: 12,
                      color: AppDesignTokens.inkMutedOf(context))),
            ),
          for (final record in records) ...[
            _ComicRow(record: record),
            if (record != records.last) const Divider(height: 12),
          ],
        ],
      ),
    );
  }
}

class _ComicRow extends StatelessWidget {
  const _ComicRow({required this.record});

  final ComicDownloadRecord record;

  ComicDetail _comic(List<String> urls) => ComicDetail(
        id: record.comicId,
        title: record.title,
        coverUrl: record.coverUrl,
        pageCount: urls.length,
        tags: const [],
        imageUrls: urls,
        currentChapterId: record.chapterId,
      );

  Future<void> _open(BuildContext context) async {
    final dir = Directory(record.localDir ?? '');
    final files = <String>[];
    if (await dir.exists()) {
      await for (final entity in dir.list()) {
        if (entity is File && entity.path.toLowerCase().endsWith('.jpg')) {
          files.add(entity.path);
        }
      }
    }
    files.sort();
    if (!context.mounted) return;
    if (files.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('本地文件已不存在')),
      );
      return;
    }
    await openComicReader(context, _comic(files));
  }

  Future<void> _retry(BuildContext context) async {
    final store = ComicDownloadStore.instance;
    final fresh = await store.retry(record.id);
    if (fresh == null || fresh.imageUrls.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('缺少原图地址，请回到阅读器重新缓存')),
        );
      }
      return;
    }
    final result = await ComicDownloadService.instance.downloadChapter(
      _comic(fresh.imageUrls),
      onProgress: (done, total) => store.progress(fresh.id, done, total),
    );
    if (result.ok) {
      await store.complete(
          fresh.id, result.savedCount, result.directory ?? '');
    } else {
      await store.fail(fresh.id, result.error ?? '下载失败');
    }
  }

  @override
  Widget build(BuildContext context) {
    final ink = AppDesignTokens.inkOf(context);
    final muted = AppDesignTokens.inkMutedOf(context);
    final downloading = record.status == DownloadStatus.downloading ||
        record.status == DownloadStatus.queued;
    final failed = record.status == DownloadStatus.failed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            SizedBox(
              width: 56,
              height: 32,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.xs),
                child: AppCachedNetworkImage(
                  imageUrl: record.coverUrl,
                  fit: BoxFit.cover,
                  errorWidget: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
            ),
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
                    failed
                        ? (record.error ?? '下载失败')
                        : '${record.chapterTitle} · ${record.savedCount} 页',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 11,
                        color: failed ? Colors.redAccent : muted),
                  ),
                ],
              ),
            ),
            if (failed)
              PressScale(child: TextButton(
                onPressed: () => _retry(context),
                child: const Text('再试一次'),
              )),
            if (!downloading && !failed)
              PressScale(child: TextButton(
                onPressed: () => _open(context),
                child: const Text('阅读'),
              )),
            PressScale(child: IconButton(
              tooltip: '移除记录',
              onPressed: () => ComicDownloadStore.instance.remove(record.id),
              icon: const Icon(Symbols.close_rounded, size: 16),
            )),
          ],
        ),
        if (downloading) ...[
          const SizedBox(height: 6),
          LinearProgressIndicator(
            value: record.progress > 0 ? record.progress : null,
            minHeight: 3,
          ),
        ],
      ],
    );
  }
}
