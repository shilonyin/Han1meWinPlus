import 'package:flutter_test/flutter_test.dart';

import 'package:han1me_win_plus/src/data/remote/han1me_api.dart';

/// 挑战失败冷却表的契约。
///
/// 2026-12-12 的日志：一次启动里连续 8 个请求各自花 12–44 秒走完 WebView 挑战、
/// 全部失败。挑战失败后没有记忆，每个新请求都要再等一遍。
///
/// 这张表的三个性质决定它能不能用：
/// 冷却期内拦住（否则等于没加）、过期后放行（否则永久卡死）、
/// 成功后解除（否则用户手动验证完还要干等）。
void main() {
  /// 可控的时钟：测试不该依赖真实时间。
  DateTime now = DateTime(2026, 12, 12, 10, 0);
  DateTime clock() => now;

  ChallengeCooldown gate([Duration d = const Duration(seconds: 30)]) =>
      ChallengeCooldown(d, clock: clock);

  group('冷却期内拦住', () {
    test('没失败过的站点不冷却', () {
      expect(gate().isCoolingDown('https://hanime1.me'), isFalse);
    });

    test('失败后立即进入冷却', () {
      final c = gate();
      c.markFailed('https://hanime1.me');
      expect(c.isCoolingDown('https://hanime1.me'), isTrue);
    });

    test('冷却快结束时仍在冷却', () {
      final c = gate();
      c.markFailed('https://hanime1.me');
      now = now.add(const Duration(seconds: 29));
      expect(c.isCoolingDown('https://hanime1.me'), isTrue);
    });

    test('不同站点互不影响', () {
      final c = gate();
      c.markFailed('https://hanime1.me');
      expect(c.isCoolingDown('https://hanime1.com'), isFalse);
      expect(c.isCoolingDown('https://hanime1.me'), isTrue);
    });
  });

  group('过期后放行', () {
    test('刚好到期后放行', () {
      final c = gate();
      c.markFailed('https://hanime1.me');
      now = now.add(const Duration(seconds: 30));
      expect(c.isCoolingDown('https://hanime1.me'), isFalse,
          reason: '到期就该放行，否则永久卡死');
    });

    test('过期后表项被清掉（不会无限长）', () {
      final c = gate();
      c.markFailed('https://hanime1.me');
      expect(c.isEmpty, isFalse);
      now = now.add(const Duration(seconds: 31));
      c.isCoolingDown('https://hanime1.me'); // 这次查询触发清理
      expect(c.isEmpty, isTrue);
    });

    test('重新失败会刷新冷却起点', () {
      final c = gate();
      c.markFailed('https://hanime1.me');
      now = now.add(const Duration(seconds: 20));
      c.markFailed('https://hanime1.me'); // 第二次失败
      now = now.add(const Duration(seconds: 20));
      // 距第一次失败 40s、距第二次 20s —— 应该仍在冷却。
      expect(c.isCoolingDown('https://hanime1.me'), isTrue,
          reason: '冷却起点该跟着最后一次失败走');
    });
  });

  group('成功后解除', () {
    test('挑战过了就不再冷却', () {
      final c = gate();
      c.markFailed('https://hanime1.me');
      expect(c.isCoolingDown('https://hanime1.me'), isTrue);
      c.markSucceeded('https://hanime1.me');
      expect(c.isCoolingDown('https://hanime1.me'), isFalse,
          reason: '用户手动完成验证后不该再被挡');
    });

    test('解除后再失败仍会冷却', () {
      final c = gate();
      c.markFailed('https://hanime1.me');
      c.markSucceeded('https://hanime1.me');
      c.markFailed('https://hanime1.me');
      expect(c.isCoolingDown('https://hanime1.me'), isTrue);
    });

    test('对没失败过的站点调 markSucceeded 是安全的', () {
      final c = gate();
      c.markSucceeded('https://hanime1.me');
      expect(c.isCoolingDown('https://hanime1.me'), isFalse);
      expect(c.isEmpty, isTrue);
    });
  });

  group('与真实场景对齐', () {
    test('30 秒冷却能挡掉日志里那 8 个请求里的后续 7 个', () {
      // 日志里的间隔是 12 秒一次，30 秒冷却应当拦住第 2、3 个。
      final c = gate();
      c.markFailed('https://hanime1.me'); // 第 1 个请求：走完 40 秒挑战后失败

      now = now.add(const Duration(seconds: 12));
      expect(c.isCoolingDown('https://hanime1.me'), isTrue, reason: '第 2 个请求应被拦');
      now = now.add(const Duration(seconds: 12));
      expect(c.isCoolingDown('https://hanime1.me'), isTrue, reason: '第 3 个请求应被拦');
      now = now.add(const Duration(seconds: 12));
      expect(c.isCoolingDown('https://hanime1.me'), isFalse, reason: '36 秒后该放行再试');
    });
  });
}
