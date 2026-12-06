/// 「加入于什么时候」这类相对时间的本地化。
///
/// 站点返回的是中文原文字（例如 `加入於 3 年前`、`加入於 5 天前`），
/// 直接显示的话切成英文界面后这一行仍是中文。
///
/// 这里只处理**能识别的相对时间**：从原文里抽出数字与单位，再按当前语言重排。
/// 认不出格式时返回 null，调用方退回原文 —— 站点改版时宁可显示原文，
/// 也不要显示一句拼坏的话。
library;

enum RelativeUnit { year, month, day, hour, minute }

/// 站点相对时间的一种写法：`{prefix}{number} {unit}{suffix}`。
///
/// 前缀（加入於 / 加入于 / Joined）与后缀（前 / ago）都可有可无，
/// 真正的判据是「数字 + 中文或英文的时间单位」。
class RelativeJoinTime {
  const RelativeJoinTime(this.prefix, this.value, this.unit);

  final String prefix;
  final int value;
  final RelativeUnit unit;
}

final _joinLabel = RegExp(
  r'^(?<prefix>.*?)\s*(?<value>\d+)\s*'
  // 长的单位写在前面：「个月」要先于「月」匹配到，否则「3 个月前」会被当成 3 个月 + 剩下的「前」。
  // 简繁都要收：简体「个月 / 小时 / 分钟」，繁体「個月 / 小時 / 分鐘」。
  r'(?<unit>个月|個月|月|年|天|日|小时|小時|時|时|分钟|分鐘|minutes?|hours?|days?|months?|years?)'
  r'\s*(?<suffix>前|ago|about)?\s*$',
  caseSensitive: false,
);

/// 解析站点的「加入时间」文案。认不出时返回 null。
///
/// 中英文单位都认：站点给中文（`加入於 3 年前`），而某些镜像站会给英文。
///
/// **绝对日期不能当相对时间**：站点的另一套写法是「加入于 2024 年 5 月」，
/// 正则同样能匹配出「2024 + 年」，会渲染成「Joined 2024 years ago」。
/// 判据是「年」后面还跟着月份且前面是四位年份 —— 那就是日期，不是「N 年前」。
RelativeJoinTime? parseJoinLabel(String? raw) {
  if (raw == null) return null;
  final text = raw.trim();
  if (text.isEmpty) return null;
  // 绝对日期：四位年份 + 年 + 月份（「2024 年 5 月」「2024年5月」）。
  if (RegExp(r'\d{4}\s*年\s*\d{1,2}\s*月').hasMatch(text)) return null;
  final match = _joinLabel.firstMatch(text);
  if (match == null) return null;
  final value = int.tryParse(match.namedGroup('value') ?? '');
  if (value == null) return null;
  // 相对时间的数量不会太大：一年就是 12 个月，一天 24 小时。
  // 「3000 年前」这种不可能出现，只可能是把年份当成了数量。
  if (value > 200) return null;
  final unitText = (match.namedGroup('unit') ?? '').toLowerCase();
  final unit = switch (unitText) {
    '年' || 'years' || 'year' => RelativeUnit.year,
    '个月' || '個月' || '月' || 'months' || 'month' => RelativeUnit.month,
    '天' || '日' || 'days' || 'day' => RelativeUnit.day,
    '小时' || '小時' || '時' || '时' || 'hours' || 'hour' => RelativeUnit.hour,
    '分钟' || '分鐘' || 'minutes' || 'minute' => RelativeUnit.minute,
    _ => null,
  };
  if (unit == null) return null;
  final prefix = (match.namedGroup('prefix') ?? '').trim();
  return RelativeJoinTime(prefix, value, unit);
}
