/// 界面显示用标题：剥掉站点塞进 og:title 的 SEO 标签。
///
/// 详情/播放器拿到的是 `og:title`，形如
/// `[社团名] 【音声付き】正题 + 差分 [中文字幕]`；而剧集列表卡片只显示正题，
/// 两边不一致、且大标题被前缀撑得很长。这里统一剥掉**开头连续的方括号标签**
/// 与**尾部噪声标签**，得到与卡片观感一致的短标题。
///
/// 下载命名、分享、搜索、观看记录等仍用完整的 [title]，不要改它们。
final _leadTag = RegExp(r'^\s*[\[【][^\]】]{1,40}[\]】]\s*');
final _tailTag = RegExp(r'[\s]*[\[【\(（][^\]】\)）]{1,12}[\]】\)）][\s]*$');
// 尾部若是集数标记（【第05話】/ (2) / #5），保留它，别当噪声剥掉。
final _episodeTag = RegExp(r'第\s*\d+\s*[话話集回巻卷]|\d+\s*[话話集回]|#\s*\d+');

String cleanDisplayTitle(String? raw) {
  final full = (raw ?? '').trim();
  if (full.isEmpty) return '';
  var text = full;
  // 开头可能有多个标签：[社团] 【音声付き】 …
  for (var i = 0; i < 6; i++) {
    final next = text.replaceFirst(_leadTag, '').trim();
    if (next == text || next.isEmpty) break;
    text = next;
  }
  // 尾部：[中文字幕] / (無修正) / [1080P] …（集数标签保留）
  for (var i = 0; i < 4; i++) {
    final match = _tailTag.firstMatch(text);
    if (match == null || _episodeTag.hasMatch(match.group(0)!)) break;
    final next = text.replaceFirst(_tailTag, '').trim();
    if (next == text || next.isEmpty) break;
    text = next;
  }
  return text.isEmpty ? full : text;
}

/// 只在旁边已有相同序号时去重。倒序片单、特别篇和仅有集号的标题仍保留原文。
String episodeTitleAfterNumber(String raw, int number) {
  final title = cleanDisplayTitle(raw);
  final match = _episodePrefix.firstMatch(title);
  if (match == null || int.tryParse(match.group(1)!) != number) return title;
  final rest = title.substring(match.end).trim();
  return rest.isEmpty ? title : rest;
}

final _episodePrefix = RegExp(r'^第\s*(\d+)\s*[话話集回]\s*[：:·、\-]?\s*');
