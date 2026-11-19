class ComicCard {
  const ComicCard({required this.id, required this.title, required this.coverUrl});
  final String id;
  final String title;
  final String coverUrl;
  Map<String, dynamic> toJson() => {'id': id, 'title': title, 'coverUrl': coverUrl};
  factory ComicCard.fromJson(Map<String, dynamic> json) => ComicCard(id: json['id'] as String? ?? '', title: json['title'] as String? ?? '', coverUrl: json['coverUrl'] as String? ?? '');
}

class ComicHome {
  const ComicHome({required this.trending, required this.latest});
  final List<ComicCard> trending;
  final List<ComicCard> latest;
  Map<String, dynamic> toJson() => {'trending': trending.map((item) => item.toJson()).toList(), 'latest': latest.map((item) => item.toJson()).toList()};
  factory ComicHome.fromJson(Map<String, dynamic> json) => ComicHome(trending: _cards(json['trending']), latest: _cards(json['latest']));
}

List<ComicCard> _cards(Object? value) => (value as List? ?? const []).whereType<Map>().map((item) => ComicCard.fromJson(Map<String, dynamic>.from(item))).toList();

class ComicSearchResult {
  const ComicSearchResult({required this.items, required this.page, required this.totalPages});
  final List<ComicCard> items;
  final int page;
  final int totalPages;
}

class ComicTag {
  const ComicTag({required this.type, required this.name, required this.path});
  final String type;
  final String name;
  final String path;
}

/// MangaDex 章节：详情页列出真实章节，点任意一章按 id 取分页图。
class ComicChapter {
  const ComicChapter({required this.id, required this.number, required this.title, required this.language, required this.pages});
  final String id;
  final String number;
  final String title;
  final String language;
  final int pages;

  Map<String, dynamic> toJson() => {'id': id, 'number': number, 'title': title, 'language': language, 'pages': pages};
  factory ComicChapter.fromJson(Map<String, dynamic> json) => ComicChapter(
        id: json['id'] as String? ?? '',
        number: json['number'] as String? ?? '',
        title: json['title'] as String? ?? '',
        language: json['language'] as String? ?? '',
        pages: json['pages'] as int? ?? 0,
      );
}

class ComicDetail {
  const ComicDetail({
    required this.id,
    required this.title,
    required this.coverUrl,
    required this.pageCount,
    required this.tags,
    required this.imageUrls,
    this.artist,
    this.uploadTime,
    this.description,
    this.chapters = const [],
    this.status,
    this.year,
    this.rating,
    this.lastChapter,
    this.author,
    this.currentChapterId,
  });
  final String id;
  final String title;
  final String coverUrl;
  final int pageCount;
  final List<ComicTag> tags;
  final List<String> imageUrls;
  final String? artist;
  final String? uploadTime;
  final String? description;
  final List<ComicChapter> chapters;
  final String? status;
  final int? year;
  final double? rating;
  final String? lastChapter;
  final String? author;

  /// 当前阅读的章节 id：进度按「漫画:章节」分开存，切章不会串页码。
  final String? currentChapterId;

  /// 切章节时只换分页图，其余元数据保持不变。
  ComicDetail copyWith({
    List<String>? imageUrls,
    int? pageCount,
    List<ComicChapter>? chapters,
    String? currentChapterId,
  }) => ComicDetail(
        id: id,
        title: title,
        coverUrl: coverUrl,
        pageCount: pageCount ?? this.pageCount,
        tags: tags,
        imageUrls: imageUrls ?? this.imageUrls,
        artist: artist,
        uploadTime: uploadTime,
        description: description,
        chapters: chapters ?? this.chapters,
        status: status,
        year: year,
        rating: rating,
        lastChapter: lastChapter,
        author: author,
        currentChapterId: currentChapterId ?? this.currentChapterId,
      );
}
