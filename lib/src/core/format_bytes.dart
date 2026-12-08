/// 字节数 → 带单位的字符串（`406 MB` / `1.5 GB`）。
///
/// 缓存管理里到处都是体积（分组卡、任务行、容量概览），统一一个口径。
/// 三位数以上不再保留小数，免得「406.3 MB」把行宽撑得比数字本身还宽。
///
/// 原本有三份实现（`cache_format.dart` 的 `formatBytes`、
/// `CacheCleaner.formatSize`、`local_media_page.dart` 的 `_formatSize`），
/// 口径各不相同 —— 同一个容量在缓存页和设置页显示的小数位不一样。
/// 现在只有这一份。
String formatBytes(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(value >= 100 || unit == 0 ? 0 : 1)} ${units[unit]}';
}
