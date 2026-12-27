// 官网站内通知与个人评论档案的数据模型。
//
// 对应官网接口：
// - `GET /notifications/dropdown`（未读角标与下拉预览）
// - `GET /notifications?filter=...&page=...`（完整通知页）
// - `POST /notifications/{id}/read`（标记单条通知已读）
// - `GET /user/{userId}/comments?sub=...&page=...`（个人评论与回复档案）

/// 与官网 `/notifications?filter=...` 对应的通知筛选类型。
enum SiteNotificationFilter {
  all('all'),
  unread('unread'),
  replies('replies'),
  likes('likes'),
  system('system');

  const SiteNotificationFilter(this.queryValue);

  final String queryValue;
}

/// 通知点击后在客户端内可跳转定位的目标（视频与可选评论/回复楼层）。
class SiteNotificationTarget {
  const SiteNotificationTarget({
    required this.videoCode,
    this.commentId,
    this.replyId,
  });

  final String videoCode;
  final String? commentId;
  final String? replyId;
}

/// 通知卡片的视觉语义分类。
enum SiteNotificationDisplayType { like, reply, other }

/// 官网站内通知单条记录。
class SiteNotification {
  const SiteNotification({
    required this.id,
    required this.kind,
    required this.actor,
    required this.message,
    required this.time,
    required this.isUnread,
    this.avatarUrl,
    this.thumbnailUrl,
    this.target,
    this.rawHref,
  });

  final String id;
  final String kind;
  final String actor;
  final String message;
  final String time;
  final String? avatarUrl;
  final String? thumbnailUrl;
  final bool isUnread;
  final SiteNotificationTarget? target;
  final String? rawHref;

  SiteNotification copyWith({bool? isUnread}) => SiteNotification(
    id: id,
    kind: kind,
    actor: actor,
    message: message,
    time: time,
    isUnread: isUnread ?? this.isUnread,
    avatarUrl: avatarUrl,
    thumbnailUrl: thumbnailUrl,
    target: target,
    rawHref: rawHref,
  );

  SiteNotificationDisplayType get displayType {
    final text = message.toLowerCase();
    // 先判定点赞：「赞了你的评论」同时包含 comment/评论，不能误归为回复。
    if (_likeMarkers.any(text.contains)) {
      return SiteNotificationDisplayType.like;
    }
    if (_replyMarkers.any(text.contains)) {
      return SiteNotificationDisplayType.reply;
    }
    return SiteNotificationDisplayType.other;
  }

  static const _likeMarkers = <String>[
    '讚好',
    '赞好',
    '讚了',
    '赞了',
    '點讚',
    '点赞',
    'like',
    'いいね',
    '高評価',
  ];
  static const _replyMarkers = <String>[
    '評論',
    '评论',
    '回覆',
    '回复',
    'comment',
    'replied',
    'reply',
    'コメント',
    '返信',
  ];
}

/// `/notifications` 整页分页结果。
class SiteNotificationPage {
  const SiteNotificationPage({
    required this.items,
    required this.currentPage,
    required this.totalPages,
    this.csrfToken,
  });

  final List<SiteNotification> items;
  final int currentPage;
  final int totalPages;
  final String? csrfToken;

  bool get hasMore => currentPage < totalPages;
}

/// `/notifications/dropdown` 下拉预览与未读角标数据。
class SiteNotificationDropdown {
  const SiteNotificationDropdown({
    required this.items,
    required this.unreadCount,
    this.csrfToken,
  });

  final List<SiteNotification> items;
  final int unreadCount;
  final String? csrfToken;
}

/// 个人评论档案筛选条件，对应官网 `/user/{id}/comments?sub=...`。
enum UserCommentHistoryFilter {
  all('all'),
  comment('comment'),
  reply('reply');

  const UserCommentHistoryFilter(this.queryValue);

  final String queryValue;
}

/// 个人评论档案单条记录的种类。
enum UserCommentHistoryKind { comment, reply }

/// 个人评论档案单条记录。
class UserCommentHistoryItem {
  const UserCommentHistoryItem({
    required this.id,
    required this.kind,
    required this.content,
    required this.date,
    this.videoCode,
    this.thumbnailUrl,
    this.context,
    this.likeCount,
    this.commentId,
    this.replyId,
  });

  final String id;
  final UserCommentHistoryKind kind;
  final String? videoCode;
  final String? thumbnailUrl;
  final String? context;
  final String content;
  final int? likeCount;
  final String date;
  final String? commentId;
  final String? replyId;
}

/// `/user/{id}/comments` 分页结果。
class UserCommentHistoryPage {
  const UserCommentHistoryPage({
    required this.items,
    required this.currentPage,
    required this.totalPages,
  });

  final List<UserCommentHistoryItem> items;
  final int currentPage;
  final int totalPages;

  bool get hasMore => currentPage < totalPages;
}
