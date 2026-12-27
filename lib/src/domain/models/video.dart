import 'video_title.dart';

class VideoCard {
  const VideoCard({
    required this.id,
    required this.title,
    required this.coverUrl,
    this.duration,
    this.views,
    this.rating,
    this.artist,
    this.uploadTime,
    this.tags = const [],
    this.heroCoverUrl = '',
  });

  final String id;
  final String title;
  final String coverUrl;
  final String? duration;
  final String? views;
  final String? rating;
  final String? artist;
  final String? uploadTime;
  final List<String> tags;

  /// Hero 大图用的**横版**封面（详情页里的 `player.poster`，带服务端签名）。
  ///
  /// 列表页只给竖版海报，横版只能进详情页拿；而那个 URL 带 `?secure=签名,时间戳`，
  /// 没法自己拼。这里把它跟着卡片一起缓存下来，拉过一次之后 Hero 就不再需要
  /// 为了换图去请求详情页。
  final String heroCoverUrl;

  /// 界面显示用短标题（剥掉 SEO 标签）；功能用途请用 [title]。
  String get displayTitle => cleanDisplayTitle(title);

  Map<String, dynamic> toJson() => {'id': id, 'title': title, 'coverUrl': coverUrl, 'duration': duration, 'views': views, 'rating': rating, 'artist': artist, 'uploadTime': uploadTime, 'tags': tags, 'heroCoverUrl': heroCoverUrl};
  factory VideoCard.fromJson(Map<String, dynamic> json) => VideoCard(id: json['id'] as String? ?? '', title: json['title'] as String? ?? '', coverUrl: json['coverUrl'] as String? ?? '', duration: json['duration'] as String?, views: json['views'] as String?, rating: json['rating'] as String?, artist: json['artist'] as String?, uploadTime: json['uploadTime'] as String?, tags: (json['tags'] as List? ?? const []).whereType<String>().toList(), heroCoverUrl: json['heroCoverUrl'] as String? ?? '');
}

class HomeSection {
  const HomeSection({required this.title, required this.videos, this.moreUrl, this.isFeatured = false});

  final String title;
  final List<VideoCard> videos;
  final String? moreUrl;
  final bool isFeatured;

  Map<String, dynamic> toJson() => {'title': title, 'videos': videos.map((video) => video.toJson()).toList(), 'moreUrl': moreUrl, 'isFeatured': isFeatured};
  factory HomeSection.fromJson(Map<String, dynamic> json) => HomeSection(title: json['title'] as String? ?? '', videos: ((json['videos'] as List?) ?? const []).whereType<Map>().map((item) => VideoCard.fromJson(Map<String, dynamic>.from(item))).toList(), moreUrl: json['moreUrl'] as String?, isFeatured: json['isFeatured'] == true);
}

class HomeFeed {
  const HomeFeed({required this.sections, this.featured = const <VideoCard>[]});

  /// 首屏推荐位，按站点给的顺序排。站点通常只给一个，首页据此决定要不要做轮播。
  final List<VideoCard> featured;
  final List<HomeSection> sections;

  Map<String, dynamic> toJson() => {'featured': featured.map((video) => video.toJson()).toList(), 'sections': sections.map((section) => section.toJson()).toList()};

  factory HomeFeed.fromJson(Map<String, dynamic> json) {
    // 老缓存里 featured 是单个对象，这里一并兼容，省得用户升级后首屏空着。
    final rawFeatured = json['featured'];
    final featured = switch (rawFeatured) {
      final Map item => <VideoCard>[VideoCard.fromJson(Map<String, dynamic>.from(item))],
      final List items => items.whereType<Map>().map((item) => VideoCard.fromJson(Map<String, dynamic>.from(item))).toList(),
      _ => const <VideoCard>[],
    };
    return HomeFeed(
      featured: featured,
      sections: ((json['sections'] as List?) ?? const []).whereType<Map>().map((item) => HomeSection.fromJson(Map<String, dynamic>.from(item))).toList(),
    );
  }
}

class PreviewItem {
  const PreviewItem({
    required this.id,
    required this.title,
    required this.coverUrl,
    this.videoTitle,
    this.brand,
    this.releaseDate,
    this.description,
    this.tags = const [],
    this.previewImages = const [],
  });

  final String id;
  final String title;
  final String coverUrl;
  final String? videoTitle;
  final String? brand;
  final String? releaseDate;
  final String? description;
  final List<String> tags;
  final List<String> previewImages;
}

class PreviewFeed {
  const PreviewFeed({required this.title, required this.description, required this.items, this.coverUrl});

  final String title;
  final String description;
  final String? coverUrl;
  final List<PreviewItem> items;
}

class VideoTag {
  const VideoTag({required this.name, this.count, this.href});

  final String name;
  final int? count;
  final String? href;
}

class VideoSource {
  const VideoSource({required this.quality, required this.url, this.type, this.headers});

  final String quality;
  final String url;
  final String? type;

  /// 播放该片源时必须带上的请求头。
  ///
  /// 部分站点（例如 missav 的 surrit CDN）会校验 Referer，缺失就直接回 403，
  /// 所以「取流时用到的 Referer/UA」要一路带到内核里（mpv 的 `http-header-fields`）。
  final Map<String, String>? headers;
}

/// 官网单部影片的可选播放版本（如不同剪辑、有码/无码或字幕版本）。
class VideoVersion {
  const VideoVersion({
    required this.key,
    required this.title,
    required this.sources,
    this.durationText,
  });

  final String key;
  final String title;
  final String? durationText;
  final List<VideoSource> sources;

  String get label =>
      durationText == null || durationText!.isEmpty ? title : '$title ($durationText)';
}

class VideoDetail {
  const VideoDetail({
    required this.id,
    required this.title,
    required this.sources,
    required this.tags,
    required this.playlist,
    required this.related,
    this.coverUrl,
    this.duration,
    this.artist,
    this.artistId,
    this.artistAvatarUrl,
    this.uploader,
    this.uploaderAvatarUrl,
    this.genre,
    this.views,
    this.rating,
    this.uploadDate,
    this.captionTitle,
    this.description,
    this.downloadUrl,
    this.csrfToken,
    this.currentUserId,
    this.subscriptionUserId,
    this.commentCount,
    this.versions = const [],
    this.activeVersionKey,
  });

  final String id;
  final String title;
  final String? coverUrl;
  final String? duration;

  /// 界面显示用短标题。
  ///
  /// 站点详情页的 og:title 是 `[社团] 正题 - Hanime1.me` 这类长标题，而剧集列表
  /// （playlist）里给本集的卡片标题就是干净的「正题」——实测 5 个页面里 4 个
  /// playlist 都含本集。优先用这份站点自己的数据，详情/播放器标题就能和列表
  /// 完全一致；只有本集不在 playlist（单集视频、本地缓存构造）时才退回剥标签。
  /// 下载命名、分享、搜索、观看记录等请用完整的 [title]。
  String get displayTitle {
    for (final item in playlist) {
      if (item.id == id && item.title.trim().isNotEmpty) {
        return item.title.trim();
      }
    }
    return cleanDisplayTitle(title);
  }
  final String? artist;
  final String? artistId;
  final String? artistAvatarUrl;
  final String? uploader;
  final String? uploaderAvatarUrl;
  final String? genre;
  final String? views;
  final String? rating;
  final String? uploadDate;
  final String? captionTitle;
  final String? description;
  final String? downloadUrl;
  final String? csrfToken;
  final String? currentUserId;
  final String? subscriptionUserId;
  final int? commentCount;
  final List<VideoTag> tags;
  final List<VideoSource> sources;
  final List<VideoVersion> versions;
  final String? activeVersionKey;
  final List<VideoCard> playlist;
  final List<VideoCard> related;

  /// 按选中版本生成替换了片源与时长的视图副本；无多版本时返回自身。
  VideoDetail resolveVersion(String? selectedKey) {
    if (versions.length < 2) return this;
    final key = (selectedKey != null && selectedKey.isNotEmpty)
        ? selectedKey
        : activeVersionKey;
    final matched =
        (key != null && key.isNotEmpty
            ? versions.where((v) => v.key == key).firstOrNull
            : null) ??
        versions.first;
    if (matched.sources.isEmpty) return this;
    return withSources(
      matched.sources,
      duration: matched.durationText?.isNotEmpty == true
          ? matched.durationText
          : duration,
      activeVersionKey: matched.key,
    );
  }

  VideoDetail withSources(
    List<VideoSource> value, {
    String? duration,
    String? activeVersionKey,
  }) => VideoDetail(
    id: id,
    title: title,
    sources: value,
    tags: tags,
    playlist: playlist,
    related: related,
    coverUrl: coverUrl,
    duration: duration ?? this.duration,
    artist: artist,
    artistId: artistId,
    artistAvatarUrl: artistAvatarUrl,
    uploader: uploader,
    uploaderAvatarUrl: uploaderAvatarUrl,
    genre: genre,
    views: views,
    rating: rating,
    uploadDate: uploadDate,
    captionTitle: captionTitle,
    description: description,
    downloadUrl: downloadUrl,
    csrfToken: csrfToken,
    currentUserId: currentUserId,
    subscriptionUserId: subscriptionUserId,
    commentCount: commentCount,
    versions: versions,
    activeVersionKey: activeVersionKey ?? this.activeVersionKey,
  );
}

class Comment {
  const Comment({required this.id, required this.username, required this.content, this.avatarUrl, this.timeAgo, this.likeCount, this.replyCount, this.hasMoreReplies = false, this.foreignId, this.likeUserId, this.likesCount, this.likesSum, this.liked = false, this.disliked = false, this.reportableId, this.reportableType, this.isReply = false});
  final String id;
  final String username;
  final String content;
  final String? avatarUrl;
  final String? timeAgo;
  final String? likeCount;
  final int? replyCount;
  final bool hasMoreReplies;
  final String? foreignId;
  final String? likeUserId;
  final int? likesCount;
  final int? likesSum;
  final bool liked;
  final bool disliked;
  final String? reportableId;
  final String? reportableType;

  /// 是否为子评论回复（新版回复带真实 `data-reply-id`，不能再靠 `id.isEmpty` 区分）。
  final bool isReply;
}

class CommentPage {
  const CommentPage({required this.comments, this.totalCount, this.csrfToken, this.currentUserId, this.hasMore = false, this.nextOffset});
  final List<Comment> comments;
  final String? totalCount;
  final String? csrfToken;
  final String? currentUserId;

  /// 首屏响应尾部是否带了「还有更多」的分页标记。
  ///
  /// 站点 2025-11 改版后首屏只给一部分评论，尾部放一个，
  /// `#comment-scroll-sentinel`（`data-has-more` / `data-next-offset`），
  /// 后续页要拿 offset 去 `loadComment` 换。旧版 DOM 没有这个哨兵，
  /// 那时首屏就是全部，[hasMore] 恒为 false。
  final bool hasMore;

  /// 下一页的 offset；[hasMore] 为真时才有值。
  final int? nextOffset;
}
