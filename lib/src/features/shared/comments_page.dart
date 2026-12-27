import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import '../../core/loading_indicators.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/keep_alive_for.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';

import '../../data/han1me_repository.dart';
import '../../domain/models/video.dart';
import '../settings/settings_controller.dart';
import '../account/account_controller.dart';
import '../../core/app_radius.dart';
import '../../core/app_design_tokens.dart';
import 'press_scale.dart';
import 'app_image_cache.dart';
import 'app_toast.dart';
import '../../core/app_dialog.dart';
import 'app_top_bar.dart';

enum CommentSort { latest, earliest, mostReplies, mostLikes, mostDislikes }

final contentCommentSortProvider = StateProvider.autoDispose
    .family<CommentSort, ({String id, String type})>(
      (ref, target) => CommentSort.latest,
    );

final contentCommentsProvider = FutureProvider.autoDispose
    .family<CommentPage, ({String id, String type})>((ref, target) async {
      keepAliveFor(ref, const Duration(minutes: 10));
      ref.watch(accountProvider);
      final settings = await ref.watch(settingsProvider.future);
      return ref
          .watch(han1meRepositoryProvider)
          .comments(settings.resolvedBaseUrl, target.id, type: target.type);
    });

/// 评论项的字体尺度（设计稿实测）。
/// 名字 13 Bold、时间 10.5、正文 13、操作文字 11.5 —— 全页只用三种文字的灰，
/// 名字/正文走 ink，时间/说明走 inkMuted，操作按钮走 inkSubtle。
const _nameSize = 13.0;
const _timeSize = 10.5;
const _bodySize = 13.0;
const _actionSize = 11.5;

class CommentsPage extends ConsumerWidget {
  const CommentsPage({
    super.key,
    required this.id,
    required this.type,
    required this.title,
  });
  final String id;
  final String type;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final target = (id: id, type: type);
    final l10n = AppLocalizations.of(context)!;
    final account = ref.watch(accountProvider).valueOrNull;
    final settings = ref.watch(settingsProvider).valueOrNull;
    final sort = ref.watch(contentCommentSortProvider(target));
    final canWrite = account != null && settings?.commentsEnabled == true;
    return Scaffold(
      backgroundColor: AppDesignTokens.pageBackgroundOf(context),
      appBar: AppTopBar(
        backgroundColor: AppDesignTokens.surfaceOf(context),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleSpacing: 0,
        title: Text(
          l10n.commentsTitle(title),
          style: TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w700,
            color: AppDesignTokens.inkOf(context),
          ),
        ),
        actions: [
          if (settings?.commentsEnabled == true)
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: _SortButton(
                value: sort,
                onSelected: (value) =>
                    ref
                            .read(contentCommentSortProvider(target).notifier)
                            .state =
                        value,
              ),
            ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(height: 1, color: AppDesignTokens.dividerOf(context)),
        ),
      ),
      body: settings?.commentsEnabled != true
          ? Center(
              child: Text(
                l10n.commentsDisabled,
                style: TextStyle(color: AppDesignTokens.inkMutedOf(context)),
              ),
            )
          : ref
                .watch(contentCommentsProvider(target))
                .when(
                  loading: () =>
                      const Center(child: M3EContainedLoadingIndicator()),
                  error: (error, _) => Center(
                    child: PressScale(
                      child: FilledButton(
                        onPressed: () =>
                            ref.invalidate(contentCommentsProvider(target)),
                        child: Text(l10n.reload),
                      ),
                    ),
                  ),
                  data: (page) => page.comments.isEmpty
                      ? Center(
                          child: Text(
                            l10n.noComments,
                            style: TextStyle(
                              color: AppDesignTokens.inkMutedOf(context),
                            ),
                          ),
                        )
                      : _commentList(
                          page,
                          settings!.blockedCommentKeywords,
                          settings.blockedCommentUsers,
                          sort,
                          target,
                          ref,
                        ),
                ),
      // 输入框已内联到列表顶部，底部只保留悬浮按钮作为快捷入口（保留原有功能）。
      floatingActionButton: canWrite
          ? FloatingActionButton(
              onPressed: () => _writeComment(context, ref, target),
              child: const Icon(Symbols.add_comment_rounded),
            )
          : null,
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

  Widget _commentList(
    CommentPage page,
    List<String> keywords,
    List<String> users,
    CommentSort sort,
    ({String id, String type}) target,
    WidgetRef ref,
  ) {
    final comments = _sort(
      _visibleComments(page.comments, keywords, users),
      sort,
    );
    final canWrite = page.csrfToken != null && page.currentUserId != null;
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(0, 12, 0, 24),
      itemCount: comments.length + 1,
      itemBuilder: (context, index) => index == 0
          ? CommentComposer(
              enabled: canWrite,
              onSubmit: (text) => _postComment(ref, target, text),
            )
          : CommentCard(
              comment: comments[index - 1],
              token: page.csrfToken,
              onChanged: () => ref.invalidate(contentCommentsProvider(target)),
            ),
    );
  }

  /// 内联输入框的发送逻辑：与 [_writeComment] 完全一致，只是文本来自输入框而不是弹窗。
  Future<void> _postComment(
    WidgetRef ref,
    ({String id, String type}) target,
    String text,
  ) async {
    if (text.isEmpty) return;
    final page = ref.read(contentCommentsProvider(target)).valueOrNull;
    if (page?.csrfToken == null || page?.currentUserId == null) return;
    final settings = await ref.read(settingsProvider.future);
    await ref
        .read(han1meRepositoryProvider)
        .postComment(
          settings.resolvedBaseUrl,
          page!.csrfToken!,
          page.currentUserId!,
          target.type,
          target.id,
          text,
        );
    ref.invalidate(contentCommentsProvider(target));
  }

  Future<void> _writeComment(
    BuildContext context,
    WidgetRef ref,
    ({String id, String type}) target,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final text = await showAppDialog<String>(
      context: context,
      builder: (_) =>
          CommentEditor(title: l10n.writeComment, hint: l10n.commentHint),
    );
    if (text == null || text.isEmpty) return;
    await _postComment(ref, target, text);
  }
}

/// 页头的排序胶囊（设计稿右上角「最热 ▾」），浅底、无描边。
class _SortButton extends StatelessWidget {
  const _SortButton({required this.value, required this.onSelected});
  final CommentSort value;
  final ValueChanged<CommentSort> onSelected;
  @override
  Widget build(BuildContext context) => MenuAnchor(
    builder: (context, controller, child) => PressScale(
      child: Material(
        color: AppDesignTokens.fieldFillOf(context),
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          onTap: controller.open,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _label(context, value),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppDesignTokens.inkSubtleOf(context),
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Symbols.expand_more_rounded,
                  size: 16,
                  color: AppDesignTokens.inkSubtleOf(context),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
    menuChildren: CommentSort.values
        .map(
          (item) => MenuItemButton(
            onPressed: () => onSelected(item),
            child: Text(_label(context, item)),
          ),
        )
        .toList(),
  );

  String _label(BuildContext context, CommentSort value) {
    final l10n = AppLocalizations.of(context)!;
    return switch (value) {
      CommentSort.latest => l10n.latest,
      CommentSort.earliest => l10n.earliest,
      CommentSort.mostReplies => l10n.mostReplies,
      CommentSort.mostLikes => l10n.mostLikes,
      CommentSort.mostDislikes => l10n.mostDislikes,
    };
  }
}

/// 列表顶部的内联评论输入框（设计稿第一张白卡）：fieldFill 圆角输入 + 右侧发送胶囊。
/// 发送后清空输入框；逻辑仍走原来的 postComment。
class CommentComposer extends StatefulWidget {
  const CommentComposer({
    super.key,
    required this.onSubmit,
    this.enabled = true,
  });
  final ValueChanged<String> onSubmit;
  final bool enabled;

  @override
  State<CommentComposer> createState() => _CommentComposerState();
}

class _CommentComposerState extends State<CommentComposer> {
  final _controller = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await Future<void>.sync(() => widget.onSubmit(text));
      if (mounted) _controller.clear();
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppDesignTokens.surfaceOf(context),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 16,
                backgroundColor: AppDesignTokens.fieldFillOf(context),
                child: Icon(
                  Symbols.edit_note_rounded,
                  size: 18,
                  color: AppDesignTokens.accentOf(context),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: AppDesignTokens.fieldFillOf(context),
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                  child: TextField(
                    controller: _controller,
                    enabled: widget.enabled,
                    minLines: 1,
                    maxLines: 4,
                    textInputAction: TextInputAction.newline,
                    style: TextStyle(
                      fontSize: _bodySize,
                      color: AppDesignTokens.inkOf(context),
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      hintText: widget.enabled
                          ? l10n.commentHint
                          : l10n.commentsDisabled,
                      hintStyle: TextStyle(
                        fontSize: _bodySize,
                        color: AppDesignTokens.inkMutedOf(context),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              PressScale(
                child: Material(
                  color: widget.enabled ? AppDesignTokens.accentOf(context) : AppDesignTokens.fieldFillOf(context),
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                    onTap: widget.enabled ? _submit : null,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 9,
                      ),
                      child: Text(
                        l10n.send,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: widget.enabled
                              ? AppDesignTokens.onAccentOf(context)
                              : AppDesignTokens.inkMutedOf(context),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class CommentCard extends ConsumerWidget {
  const CommentCard({
    super.key,
    required this.comment,
    required this.token,
    required this.onChanged,
    this.videoCoverUrl,
    this.highlighted = false,
    this.highlightReplyId,
  });
  final Comment comment;
  final String? token;
  final VoidCallback onChanged;

  /// 所属视频的封面。
  ///
  /// **只在该评论拿不到头像时用**：从封面裁出的一小块画面当占位。
  /// 站点给的头像多数是真实头像，直接显示；个别用户没设头像或接口没给时，
  /// 默认图很多人是同一张，一屏看起来全是同一个头，这时用封面的不同区域
  /// 至少能区分开。视觉上和「视频帧」一致，又不需要为每条评论单独起播放器
  /// 抓帧 —— 抓帧会拖慢整页并占满解码器。
  final String? videoCoverUrl;

  /// 通知中心或评论档案定位过来时高亮该条评论或回复。
  final bool highlighted;

  /// 打开子回复弹层时要高亮的目标子回复 ID（对应新版 `data-reply-id`）。
  final String? highlightReplyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final hasAvatar = comment.avatarUrl?.isNotEmpty == true;
    final initial = comment.username.isNotEmpty
        ? comment.username.characters.first
        : '?';
    final accent = AppDesignTokens.accentOf(context);
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
      decoration: BoxDecoration(
        color: AppDesignTokens.surfaceOf(context),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: highlighted ? Border.all(color: accent, width: 1.5) : null,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.md),
            child: SizedBox(
              width: 36,
              height: 36,
              child: hasAvatar
                  // 站点给了头像就显示它 —— 评论区的头像就该是评论者自己。
                  ? CircleAvatar(
                      backgroundColor: AppDesignTokens.fieldFillOf(context),
                      backgroundImage: appNetworkImage(comment.avatarUrl!),
                    )
                  : (videoCoverUrl ?? '').isNotEmpty
                      // 拿不到头像时用封面裁出的一小块画面兜底：站点的默认头像
                      // 很多人是同一张图，一屏看起来全是同一个头。
                      ? _CommentFrameAvatar(
                          coverUrl: videoCoverUrl!,
                          seed: comment.id,
                        )
                      : CircleAvatar(
                          backgroundColor: AppDesignTokens.fieldFillOf(context),
                          child: Text(
                            initial,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppDesignTokens.inkSubtleOf(context),
                            ),
                          ),
                        ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Flexible(
                      child: Text(
                        comment.username,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: _nameSize,
                          fontWeight: FontWeight.w700,
                          color: AppDesignTokens.inkOf(context),
                        ),
                      ),
                    ),
                    if (comment.timeAgo != null) ...[
                      const SizedBox(width: 8),
                      Text(
                        comment.timeAgo!,
                        style: TextStyle(
                          fontSize: _timeSize,
                          color: AppDesignTokens.inkMutedOf(context),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  comment.content,
                  style: TextStyle(
                    fontSize: _bodySize,
                    height: 1.45,
                    color: AppDesignTokens.inkOf(context),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    _ActionText(
                      label: comment.replyCount == null
                          ? l10n.viewReplies
                          : l10n.viewRepliesCount(comment.replyCount!),
                      visible: !comment.isReply && comment.hasMoreReplies,
                      onTap: () => _showReplies(context, ref),
                    ),
                    _ActionText(
                      label: l10n.reply,
                      visible: !comment.isReply && comment.id.isNotEmpty,
                      onTap: token == null ? null : () => _reply(context, ref),
                    ),
                    const Spacer(),
                    _VotePill(
                      icon: Symbols.thumb_up_rounded,
                      filled: comment.liked,
                      value:
                          comment.likesSum?.toString() ??
                          comment.likeCount ??
                          '0',
                      onTap: token == null ? null : () => _vote(ref, true),
                    ),
                  ],
                ),
              ],
            ),
          ),
          MenuAnchor(
            builder: (context, controller, child) => PressScale(
              child: IconButton(
                tooltip: l10n.more,
                onPressed: controller.open,
                icon: Icon(
                  Symbols.more_vert_rounded,
                  size: 18,
                  color: AppDesignTokens.inkMutedOf(context),
                ),
                visualDensity: VisualDensity.compact,
              ),
            ),
            menuChildren: [
              MenuItemButton(
                onPressed: token == null ? null : () => _report(context, ref),
                leadingIcon: const Icon(Symbols.flag_rounded),
                child: Text(l10n.report),
              ),
              MenuItemButton(
                onPressed: () => _filterUser(ref),
                leadingIcon: const Icon(Symbols.person_off_rounded),
                child: Text(l10n.filter),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _vote(WidgetRef ref, bool positive) async {
    if (token == null) return;
    final settings = await ref.read(settingsProvider.future);
    await ref
        .read(han1meRepositoryProvider)
        .voteComment(settings.resolvedBaseUrl, token!, comment, positive);
    onChanged();
  }

  Future<void> _reply(BuildContext context, WidgetRef ref) async {
    final text = await showAppDialog<String>(
      context: context,
      builder: (_) =>
          CommentEditor(title: AppLocalizations.of(context)!.replyComment),
    );
    if (text == null || text.isEmpty || token == null) return;
    final settings = await ref.read(settingsProvider.future);
    await ref
        .read(han1meRepositoryProvider)
        .replyComment(settings.resolvedBaseUrl, token!, comment.id, text);
    onChanged();
  }

  Future<void> _showReplies(BuildContext context, WidgetRef ref) async {
    final settings = await ref.read(settingsProvider.future);
    final page = await ref
        .read(han1meRepositoryProvider)
        .replies(settings.resolvedBaseUrl, comment.id);
    if (!context.mounted) return;
    await showAppSheet<void>(
      context: context,
      builder: (context) => ColoredBox(
        // 底色沿用页面背景：与原底部弹层一致，不用主题的 surface。
        color: AppDesignTokens.pageBackgroundOf(context),
        child: SafeArea(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: 8),
            itemCount: page.comments.length,
            itemBuilder: (context, index) {
              final reply = page.comments[index];
              final isTarget =
                  highlightReplyId != null &&
                  highlightReplyId!.isNotEmpty &&
                  (reply.id == highlightReplyId ||
                      reply.foreignId == highlightReplyId);
              return CommentCard(
                comment: reply,
                token: token,
                videoCoverUrl: videoCoverUrl,
                highlighted: isTarget,
                onChanged: onChanged,
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _filterUser(WidgetRef ref) => ref
      .read(settingsProvider.notifier)
      .saveChanges(
        (current) =>
            current.blockedCommentUsers.any(
              (user) => user.toLowerCase() == comment.username.toLowerCase(),
            )
            ? current
            : current.copyWith(
                blockedCommentUsers: [
                  ...current.blockedCommentUsers,
                  comment.username,
                ],
              ),
      );

  Future<void> _report(BuildContext context, WidgetRef ref) async {
    final account = ref.read(accountProvider).valueOrNull;
    if (token == null || account?.id == null) return;
    final reasons = await _reportReasons(context);
    if (!context.mounted || reasons.isEmpty) return;
    final reason = await showAppDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(AppLocalizations.of(context)!.report),
        children: reasons
            .map(
              (item) => SimpleDialogOption(
                onPressed: () => Navigator.pop(context, item),
                child: Text(item),
              ),
            )
            .toList(),
      ),
    );
    if (reason == null) return;
    final settings = await ref.read(settingsProvider.future);
    await ref
        .read(han1meRepositoryProvider)
        .reportComment(
          settings.resolvedBaseUrl,
          token!,
          account!.id!,
          comment,
          reason,
        );
    if (context.mounted) {
      showAppToast(
        context,
        AppLocalizations.of(context)!.reportSubmitted,
        icon: Symbols.check_circle_rounded,
      );
    }
  }

  Future<List<String>> _reportReasons(BuildContext context) async {
    // 语言在 await 之前算好：读资源是异步的，回来时再拿 context 取 locale 会踩跨 async gap 的坑。
    final Locale currentLocale = Localizations.localeOf(context);
    final json = await DefaultAssetBundle.of(
      context,
    ).loadString('assets/search_options/report_reason.json');
    final locale = currentLocale.languageCode == 'zh'
        ? (currentLocale.scriptCode == 'Hant' ||
                  currentLocale.countryCode == 'TW'
              ? 'zh-rTW'
              : 'zh-rCN')
        : 'en';
    return (jsonDecode(json) as List)
        .whereType<Map>()
        .map(
          (item) =>
              (item['lang'] as Map?)?[locale] as String? ??
              item['reason_key'] as String? ??
              '',
        )
        .where((item) => item.isNotEmpty)
        .toList();
  }
}

/// 评论头像取自视频封面里裁出的一小块画面。
///
/// 做法是把封面放大到若干倍后按 seed 平移到不同位置。
/// 看起来就像从视频里截下来的不同一帧。
/// 同一部片子下每条评论的画面都不一样。
/// 不另起播放器抓帧。
/// 那要每条评论 decode 一次，评论一多整页就卡死了。
class _CommentFrameAvatar extends StatelessWidget {
  const _CommentFrameAvatar({required this.coverUrl, required this.seed});

  final String coverUrl;
  final String seed;

  /// 横向可取的位置数：seed 决定落在第几块。
  static const _slides = 6;

  @override
  Widget build(BuildContext context) {
    // 用 seed 的字符和取模，保证同一条评论每次渲染位置稳定。
    final hash = seed.codeUnits.fold<int>(0, (sum, unit) => sum + unit);
    final index = hash % _slides;
    // 横向 6 等分取景；纵向略微偏移，避免每条都切在同一水平线上。
    final dx = index / (_slides - 1);
    final dy = ((hash ~/ _slides) % 3) / 2;
    return ClipRect(
      child: OverflowBox(
        // 放大到 2.4 倍，留出平移余量。
        maxWidth: 36 * 2.4,
        maxHeight: 36 * 2.4,
        alignment: Alignment(-1 + dx * 2, -1 + dy * 2),
        child: AppCachedNetworkImage(
          imageUrl: coverUrl,
          fit: BoxFit.cover,
          memCacheWidth: 128,
          fadeInDuration: Duration.zero,
          fadeOutDuration: Duration.zero,
          placeholder: (context, url) =>
              ColoredBox(color: AppDesignTokens.fieldFillOf(context)),
          errorWidget: (context, url, error) => ColoredBox(
            color: AppDesignTokens.fieldFillOf(context),
            child: Icon(
              Symbols.movie_rounded,
              size: 16,
              color: AppDesignTokens.inkMutedOf(context),
            ),
          ),
        ),
      ),
    );
  }
}

/// 评论底部的文字操作（回复 / 举报 / 查看回复），11.5 灰、无按钮描边。
class _ActionText extends StatelessWidget {
  const _ActionText({
    required this.label,
    required this.visible,
    required this.onTap,
  });
  final String label;
  final bool visible;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    if (!visible) return const SizedBox.shrink();
    return PressScale(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.xs),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Text(
            label,
            style: TextStyle(
              fontSize: _actionSize,
              color: AppDesignTokens.inkSubtleOf(context),
            ),
          ),
        ),
      ),
    );
  }
}

/// 右侧的点赞胶囊（设计稿「♥ 42」浅底圆角胶囊）。
class _VotePill extends StatelessWidget {
  const _VotePill({
    required this.icon,
    required this.filled,
    required this.value,
    required this.onTap,
  });
  final IconData icon;
  final bool filled;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => PressScale(
    child: Material(
      color: AppDesignTokens.fieldFillOf(context),
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 14,
                fill: filled ? 1 : 0,
                color: AppDesignTokens.accentOf(context),
              ),
              const SizedBox(width: 4),
              Text(
                value,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: AppDesignTokens.inkSubtleOf(context),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class CommentEditor extends StatefulWidget {
  const CommentEditor({super.key, required this.title, this.hint});
  final String title;
  final String? hint;
  @override
  State<CommentEditor> createState() => _CommentEditorState();
}

class _CommentEditorState extends State<CommentEditor> {
  final _controller = TextEditingController();
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _controller,
      autofocus: true,
      minLines: 3,
      maxLines: 6,
      decoration: InputDecoration(hintText: widget.hint),
    ),
    actions: [
      PressScale(
        child: TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(AppLocalizations.of(context)!.cancel),
        ),
      ),
      PressScale(
        child: FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text.trim()),
          child: Text(AppLocalizations.of(context)!.send),
        ),
      ),
    ],
  );
}
