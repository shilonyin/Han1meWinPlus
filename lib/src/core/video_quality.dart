import '../domain/models/video.dart';

/// 画质标签的展示文案与排序。
///
/// 站点给的是 `<source size="2160">` 这样的裸数字，且**顺序不保证**，
/// （实测有 720 排在 1080 前面的）。直接照原样显示会得到「2160」而不是「4K」，
/// 而且最高画质常常不在菜单第一个，用户每次都要扫一遍。

/// 从画质标签里取出数字（`'1080p'` → `1080`、`'4K'`/`'4K60fps'`/`'4Kp'` → `2160`、`'2K'` → `1440`、`'8K'` → `4320`）；取不到返回 null。
int? qualityNumberOf(String? label) {
  if (label == null) return null;
  if (RegExp(r'(?:^|[^a-z0-9])8k(?:\d*fps|p|\d*)?(?:[^a-z0-9]|$)', caseSensitive: false).hasMatch(label)) {
    return 4320;
  }
  if (RegExp(r'(?:^|[^a-z0-9])(?:4k(?:\d*fps|p|\d*)?|uhd)(?:[^a-z0-9]|$)', caseSensitive: false).hasMatch(label)) {
    return 2160;
  }
  if (RegExp(r'(?:^|[^a-z0-9])2k(?:\d*fps|p|\d*)?(?:[^a-z0-9]|$)', caseSensitive: false).hasMatch(label)) {
    return 1440;
  }
  return int.tryParse(RegExp(r'\d+').firstMatch(label)?.group(0) ?? '');
}

/// 画质标签的展示文案。
///
/// 取不到数字的标签**原样返回** —— AV 源有「Default」这类非数字标签，
/// 不编造。
String qualityLabelOf(String quality) {
  final height = qualityNumberOf(quality);
  if (height == null) return quality;
  return switch (height) {
    4320 => '8K',
    2160 => '4K',
    1440 => '2K',
    _ => '${height}P',
  };
}

/// 画质菜单的排序：**从高到低**，取不到数字的排最后。
///
/// 只影响菜单显示与选源稳定性，不改 `pickSourceToLoad` 的「离偏好最近」语义。
List<VideoSource> sortSourcesByQuality(List<VideoSource> sources) {
  // 带原下标排序再还原，保证是**稳定**排序：同画质保持站点原顺序，
  // 菜单项不会在两次重建之间来回跳。
  final indexed = sources.indexed.toList();
  indexed.sort((a, b) {
    final qa = qualityNumberOf(a.$2.quality);
    final qb = qualityNumberOf(b.$2.quality);
    if (qa == null && qb == null) return a.$1.compareTo(b.$1);
    // 取不到数字的一律排最后，彼此之间保持原顺序。
    if (qa == null) return 1;
    if (qb == null) return -1;
    if (qa == qb) return a.$1.compareTo(b.$1);
    return qb.compareTo(qa);
  });
  return [for (final (_, source) in indexed) source];
}
