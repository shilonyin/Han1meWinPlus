import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/loading_indicators.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';
import '../../data/han1me_repository.dart';
import '../../domain/models/video.dart';
import '../settings/settings_controller.dart';
import '../shared/comments_page.dart'
    show CommentCard, CommentEditor, CommentSort;
import '../shared/press_scale.dart';
import 'comment_episode_dialog.dart';
import 'comments_controller.dart';
import 'video_controller.dart';
import '../../core/app_dialog.dart';
import '../../core/app_design_tokens.dart';

Future<void> writeSelectedVideoComment(
  BuildContext context,
  WidgetRef ref,
  String parentVideoId,
) async {
  final id = ref.read(selectedCommentVideoIdProvider(parentVideoId));
  final text = await showAppDialog<String>(
    context: context,
    builder: (_) =>
        CommentEditor(title: AppLocalizations.of(context)!.writeComment),
  );
  final page = ref.read(commentsProvider(id)).valueOrNull;
  if (text == null ||
      text.isEmpty ||
      page?.csrfToken == null ||
      page?.currentUserId == null)
    return;
  final settings = await ref.read(settingsProvider.future);
  await ref
      .read(han1meRepositoryProvider)
      .postComment(
        settings.resolvedBaseUrl,
        page!.csrfToken!,
        page.currentUserId!,
        'video',
        id,
        text,
      );
  ref.invalidate(commentsProvider(id));
}

class VideoCommentsView extends ConsumerStatefulWidget {
  const VideoCommentsView({super.key, required this.video, this.physics});

  final VideoDetail video;

  /// 滚动方式。嵌在整页滚动里时传 `NeverScrollableScrollPhysics`：
  /// 否则评论自己的 `CustomScrollView` 会把滚轮吃掉，外层页面滚不动。
  final ScrollPhysics? physics;

  @override
  ConsumerState<VideoCommentsView> createState() => _VideoCommentsViewState();
}

class _VideoCommentsViewState extends ConsumerState<VideoCommentsView>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return CustomScrollView(
      physics: widget.physics,
      slivers: [
        VideoCommentSlivers(video: widget.video),
        const SliverToBoxAdapter(child: SizedBox(height: 144)),
      ],
    );
  }
}

/// 主窗口与播放侧栏共用同一份评论列表，各自的外层视口负责滚动。
class VideoCommentSlivers extends ConsumerWidget {
  const VideoCommentSlivers({super.key, required this.video});
  final VideoDetail video;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = ref.watch(selectedCommentVideoIdProvider(video.id));
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: _CommentEpisodeBar(
            video: video,
            commentVideoId: id,
            onSelected: (value) =>
                ref
                        .read(selectedCommentVideoIdProvider(video.id).notifier)
                        .state =
                    value,
          ),
        ),
        _CommentsSliver(id: id, coverUrl: video.coverUrl),
      ],
    );
  }
}

class _CommentEpisodeBar extends ConsumerWidget {
  const _CommentEpisodeBar({
    required this.video,
    required this.commentVideoId,
    required this.onSelected,
  });

  final VideoDetail video;
  final String commentVideoId;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = video.playlist
        .where((episode) => episode.id == commentVideoId)
        .firstOrNull;
    final title = selected?.displayTitle ?? video.displayTitle;
    final sort = ref.watch(videoCommentSortProvider(commentVideoId));
    final l10n = AppLocalizations.of(context)!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          if (video.playlist.length > 1)
            PressScale(
              child: IconButton(
                tooltip: l10n.episodeList,
                onPressed: () async {
                  final episode = await showCommentEpisodeDialog(
                    context,
                    episodes: video.playlist,
                    selectedId: commentVideoId,
                  );
                  if (context.mounted && episode != null)
                    onSelected(episode.id);
                },
                icon: const Icon(Symbols.switch_video_rounded),
              ),
            ),
          MenuAnchor(
            builder: (context, controller, child) => PressScale(
              child: IconButton(
                tooltip: l10n.sort(_sortLabel(context, sort)),
                onPressed: () =>
                    controller.isOpen ? controller.close() : controller.open(),
                icon: const Icon(Symbols.sort_rounded),
              ),
            ),
            menuChildren: CommentSort.values
                .map(
                  (item) => MenuItemButton(
                    leadingIcon: item == sort
                        ? Icon(
                            Symbols.check_rounded,
                            size: 18,
                            color: AppDesignTokens.accentOf(context),
                          )
                        : const SizedBox.square(dimension: 18),
                    onPressed: () =>
                        ref
                                .read(
                                  videoCommentSortProvider(
                                    commentVideoId,
                                  ).notifier,
                                )
                                .state =
                            item,
                    child: Text(
                      _sortLabel(context, item),
                      style: item == sort
                          ? TextStyle(color: AppDesignTokens.accentOf(context))
                          : null,
                    ),
                  ),
                )
                .toList(),
          ),
        ],
      ),
    );
  }
}

String _sortLabel(BuildContext context, CommentSort value) {
  final l10n = AppLocalizations.of(context)!;
  return switch (value) {
    CommentSort.latest => l10n.latest,
    CommentSort.earliest => l10n.earliest,
    CommentSort.mostReplies => l10n.mostReplies,
    CommentSort.mostLikes => l10n.mostLikes,
    CommentSort.mostDislikes => l10n.mostDislikes,
  };
}

class _CommentsSliver extends ConsumerWidget {
  const _CommentsSliver({required this.id, this.coverUrl});

  final String id;

  /// 所属视频封面，评论头像据此裁出不同画面。
  final String? coverUrl;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sort = ref.watch(videoCommentSortProvider(id));
    final settings = ref.watch(settingsProvider).valueOrNull;
    if (settings?.commentsEnabled != true)
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Center(
            child: Text(AppLocalizations.of(context)!.commentsDisabled),
          ),
        ),
      );
    return ref
        .watch(commentsProvider(id))
        .when(
          loading: () => const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: M3EContainedLoadingIndicator()),
            ),
          ),
          error: (error, stackTrace) => SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(AppLocalizations.of(context)!.commentsLoadFailed),
                  Text('$error', style: Theme.of(context).textTheme.bodySmall),
                  PressScale(
                    child: FilledButton(
                      onPressed: () => ref.invalidate(commentsProvider(id)),
                      child: Text(AppLocalizations.of(context)!.retry),
                    ),
                  ),
                ],
              ),
            ),
          ),
          data: (page) => page.comments.isEmpty
              ? SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Center(
                      child: Text(AppLocalizations.of(context)!.noComments),
                    ),
                  ),
                )
              : _commentList(
                  page,
                  settings!.blockedCommentKeywords,
                  settings.blockedCommentUsers,
                  sort,
                  ref,
                ),
        );
  }

  Widget _commentList(
    CommentPage page,
    List<String> keywords,
    List<String> users,
    CommentSort sort,
    WidgetRef ref,
  ) {
    final comments = _sort(
      _visibleComments(page.comments, keywords, users),
      sort,
    );
    if (comments.isEmpty) {
      return SliverToBoxAdapter(
        child: Builder(
          builder: (context) => Padding(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: Text(AppLocalizations.of(context)!.noComments),
            ),
          ),
        ),
      );
    }
    return SliverList.builder(
      itemCount: comments.length,
      itemBuilder: (context, index) => CommentCard(
        comment: comments[index],
        token: page.csrfToken,
        videoCoverUrl: coverUrl,
        onChanged: () => ref.invalidate(commentsProvider(id)),
      ),
    );
  }

  List<Comment> _sort(List<Comment> comments, CommentSort sort) {
    final result = [...comments];
    result.sort(
      (left, right) => switch (sort) {
        CommentSort.latest => right.id.compareTo(left.id),
        CommentSort.earliest => left.id.compareTo(right.id),
        CommentSort.mostReplies => (right.replyCount ?? 0).compareTo(
          left.replyCount ?? 0,
        ),
        CommentSort.mostLikes => (right.likesSum ?? 0).compareTo(
          left.likesSum ?? 0,
        ),
        CommentSort.mostDislikes =>
          ((right.likesCount ?? 0) - (right.likesSum ?? 0)).compareTo(
            (left.likesCount ?? 0) - (left.likesSum ?? 0),
          ),
      },
    );
    return result;
  }

  List<Comment> _visibleComments(
    List<Comment> comments,
    List<String> keywords,
    List<String> users,
  ) => comments
      .where(
        (comment) =>
            !keywords.any(
              (keyword) =>
                  comment.content.toLowerCase().contains(keyword.toLowerCase()),
            ) &&
            !users.any(
              (user) =>
                  comment.username.toLowerCase().contains(user.toLowerCase()),
            ),
      )
      .toList();
}
