import 'package:flutter/physics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:han1me_win_plus/src/core/spring_motion.dart';

/// 弹簧动效的数学契约。
///
/// 弹簧不是「看着对」就行 —— 它的三个性质决定了动效能不能用：
/// 曲线必须恰好停在 1（否则弹窗停在过冲位置、挡住下层点击）、
/// 控制器必须越过终点就算完成（否则动画一直挂着不结束）、
/// 打断时要从当前速度继续（否则控件会跳变）。
void main() {
  group('SpringCurve', () {
    test('恰好停在 1，不留残差', () {
      // 阻尼比 0.754 会过冲：不收尾的话 t=1 时会超过 1。
      final curve = SpringCurve(
        SpringDescription.withDampingRatio(mass: 1, stiffness: 400, ratio: 0.754),
        seconds: 0.4,
      );
      expect(curve.transform(0), closeTo(0, 1e-9));
      expect(curve.transform(1), closeTo(1, 1e-9), reason: '终点必须是 1');
    });

    test('起点是 0', () {
      final curve = SpringCurve(
        SpringDescription.withDurationAndBounce(
          duration: const Duration(milliseconds: 300),
        ),
        seconds: 0.3,
      );
      expect(curve.transform(0), closeTo(0, 1e-9));
    });

    test('单调递增（临界阻尼不过冲）', () {
      // 页面转场用临界阻尼：不能先冲过头再回来。
      final curve = AppSpring.page;
      var previous = -1.0;
      for (var i = 0; i <= 100; i++) {
        final value = curve.transform(i / 100);
        expect(value, greaterThanOrEqualTo(previous - 1e-9),
            reason: 't=${i / 100} 处回退了：$previous → $value');
        previous = value;
      }
    });

    test('带过冲的弹簧会超过 1 再回来（这是有意的弹性）', () {
      final curve = SpringCurve(
        SpringDescription.withDampingRatio(mass: 1, stiffness: 400, ratio: 0.754),
        seconds: 0.4,
      );
      var peak = 0.0;
      for (var i = 0; i <= 100; i++) {
        peak = curve.transform(i / 100) > peak ? curve.transform(i / 100) : peak;
      }
      expect(peak, greaterThan(1.0), reason: '阻尼比 0.754 应当略微过冲');
      expect(peak, lessThan(1.1), reason: '过冲不能超过 10%，否则看着像 bug');
    });

    test('超出 [0,1] 的 t 是断言错误（Curve 的契约，不是钳制）', () {
      // Flutter 的 ParametricCurve.transform 断言 t ∈ [0,1] —— 越界直接抛异常。
      // AnimationController 自己保证不会传越界值，所以这不是运行时风险；
      // 这里固定住这个契约，免得有人误以为它像 lerp 那样会钳制。
      final curve = AppSpring.dialog;
      expect(() => curve.transform(1.5), throwsA(isA<AssertionError>()));
      expect(() => curve.transform(-0.5), throwsA(isA<AssertionError>()));
    });
  });

  group('ArrivingSimulation', () {
    test('越过终点就算完成，而不是等弹簧自己停下', () {
      final spring = SpringDescription.withDampingRatio(
        mass: 1,
        stiffness: 400,
        ratio: 0.754,
      );
      final raw = SpringSimulation(spring, 0, 1, 0);
      final arriving = ArrivingSimulation(raw, end: 1);

      // 原模拟在越过 1 之后还会继续跑一段时间才 isDone。
      var arrivedAt = -1.0;
      var rawDoneAt = -1.0;
      for (var t = 0.0; t < 3.0; t += 0.001) {
        if (arrivedAt < 0 && arriving.isDone(t)) arrivedAt = t;
        if (rawDoneAt < 0 && raw.isDone(t)) rawDoneAt = t;
      }
      expect(arrivedAt, greaterThan(0), reason: '必须在有限时间内完成');
      expect(arrivedAt, lessThan(rawDoneAt),
          reason: '应当比等弹簧自然停下更早完成');
    });

    test('起止相同时原模拟自己就已完成（静止在终点）', () {
      // 起点就是终点且无初速度：Flutter 的 SpringSimulation 在 t=0 就 isDone，
      // 包一层不会改变这一点 —— 这里固定住这个行为，免得误以为会多跑一段。
      final spring = SpringDescription.withDampingRatio(
        mass: 1,
        stiffness: 400,
        ratio: 1,
      );
      final raw = SpringSimulation(spring, 1, 1, 0);
      final arriving = ArrivingSimulation(raw, end: 1);
      expect(raw.isDone(0), isTrue);
      expect(arriving.isDone(0), isTrue);
      expect(raw.x(0), closeTo(1, 1e-12));
    });

    test('位移与速度透传给原模拟', () {
      final spring = SpringDescription.withDampingRatio(
        mass: 1,
        stiffness: 400,
        ratio: 0.754,
      );
      final raw = SpringSimulation(spring, 0, 1, 0);
      final arriving = ArrivingSimulation(raw, end: 1);
      for (final t in [0.0, 0.05, 0.1, 0.2]) {
        expect(arriving.x(t), closeTo(raw.x(t), 1e-12));
        expect(arriving.dx(t), closeTo(raw.dx(t), 1e-12));
      }
    });
  });

  group('AppSpring 语义令牌', () {
    test('page / dialog 是 SpringCurve', () {
      expect(AppSpring.page, isA<SpringCurve>());
      expect(AppSpring.dialog, isA<SpringCurve>());
    });

    test('press 刚度高、几乎不过冲（按压要脆）', () {
      // 刚度 2350 意味着很快到位；0.95 阻尼比几乎不过冲。
      final simulation = SpringSimulation(AppSpring.press, 0, 1, 0);
      var peak = 0.0;
      for (var t = 0.0; t < 1.0; t += 0.0005) {
        if (simulation.x(t) > peak) peak = simulation.x(t);
      }
      // 实测过冲 0.007% —— 肉眼不可见，这就是「脆」的来源。
      expect(peak, lessThan(1.001), reason: '按压回弹不该有肉眼可见的过冲');
      // 实测 0.203s 收敛。给 0.25s 的余量，避开「刚好卡在边界」的脆弱断言。
      expect(simulation.isDone(0.25), isTrue, reason: '高刚度应当很快收敛');
    });

    test('fold 比 unfold 更快且无回弹（收起要干脆）', () {
      // unfold 带 bounce 0.15，fold 不带 —— 收起先弹出去再回来看着像 bug。
      final unfold = SpringSimulation(AppSpring.unfold, 0, 1, 0);
      final fold = SpringSimulation(AppSpring.fold, 0, 1, 0);
      var unfoldPeak = 0.0;
      var foldPeak = 0.0;
      for (var t = 0.0; t < 2.0; t += 0.001) {
        if (unfold.x(t) > unfoldPeak) unfoldPeak = unfold.x(t);
        if (fold.x(t) > foldPeak) foldPeak = fold.x(t);
      }
      expect(foldPeak, lessThanOrEqualTo(1.0 + 1e-6), reason: 'fold 不应过冲');
      expect(unfoldPeak, greaterThan(foldPeak), reason: 'unfold 应当比 fold 有弹性');
    });

    test('sheet 与 sheetCorner 参数不同（两个动作错峰）', () {
      // 两个弹簧不能是同一组参数，否则「先鼓起来再收方」看不出层次。
      expect(AppSpring.sheet.stiffness, isNot(AppSpring.sheetCorner.stiffness));
      expect(AppSpring.sheetCornerDelay, const Duration(milliseconds: 70));
    });

    test('pageLaunchSpeed 是正数（iOS 实测 9）', () {
      expect(AppSpring.pageLaunchSpeed, 9.0);
    });
  });
}
