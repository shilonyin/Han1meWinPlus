// 站点「加入时间」文案的解析。
//
// 站点返回中文原文（`加入於 3 年前`），切成英文界面后这一行仍是中文。
// 解析成「数值 + 单位」之后才能按当前语言重排。
//
// 关键约束：认不出格式时必须返回 null，调用方退回原文。
// 宁可显示一句中文原文，也不要显示一句拼坏的话。
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/domain/relative_join_time.dart';

void main() {
  test('中文的年前 / 月前 / 天前 / 小时前 / 分钟前', () {
    expect(parseJoinLabel('加入於 3 年前')?.value, 3);
    expect(parseJoinLabel('加入於 3 年前')?.unit, RelativeUnit.year);

    expect(parseJoinLabel('加入於 5 个月前')?.unit, RelativeUnit.month);
    expect(parseJoinLabel('加入於 12 天前')?.unit, RelativeUnit.day);
    expect(parseJoinLabel('加入於 2 小时前')?.unit, RelativeUnit.hour);
    expect(parseJoinLabel('加入於 30 分钟前')?.unit, RelativeUnit.minute);
  });

  test('繁体写法同样认得', () {
    expect(parseJoinLabel('加入於 5 個月前')?.unit, RelativeUnit.month);
    expect(parseJoinLabel('加入於 2 小時前')?.unit, RelativeUnit.hour);
    expect(parseJoinLabel('加入於 30 分鐘前')?.unit, RelativeUnit.minute);
  });

  test('英文写法也认得（镜像站可能返回英文）', () {
    expect(parseJoinLabel('Joined 3 years ago')?.value, 3);
    expect(parseJoinLabel('Joined 3 years ago')?.unit, RelativeUnit.year);
    expect(parseJoinLabel('Joined 5 months ago')?.unit, RelativeUnit.month);
    expect(parseJoinLabel('Joined 12 days ago')?.unit, RelativeUnit.day);
  });

  test('没有前缀也认得', () {
    expect(parseJoinLabel('3 年前')?.value, 3);
  });

  test('认不出的格式返回 null，由调用方退回原文', () {
    expect(parseJoinLabel(null), isNull);
    expect(parseJoinLabel(''), isNull);
    expect(parseJoinLabel('很久以前'), isNull, reason: '没有数字');
    expect(parseJoinLabel('2024-01-01 加入'), isNull, reason: '绝对日期不是相对时间');
    // 站点的另一套写法：四位年份 + 年 + 月份。正则能匹配出「2024 + 年」，
    // 但那是日期，不能渲染成「Joined 2024 years ago」。
    expect(parseJoinLabel('加入于 2024 年 5 月'), isNull, reason: '绝对日期不能当相对时间');
    expect(parseJoinLabel('加入於 2024 年 5 月'), isNull);
    // 数量大得离谱，只可能是把年份当数量了。
    expect(parseJoinLabel('加入於 3000 年前'), isNull, reason: '数量超出合理范围');
    expect(parseJoinLabel('加入於 3 光年前'), isNull, reason: '单位不认识');
  });

  test('数字取得到，单位正确（防止「3 个月」被当成 3 年）', () {
    expect(parseJoinLabel('加入於 3 个月前')?.unit, RelativeUnit.month);
    expect(parseJoinLabel('加入於 3 个月前')?.value, 3);
    expect(parseJoinLabel('加入於 3 个月')?.unit, RelativeUnit.month, reason: '没有「前」也算');
  });
}
