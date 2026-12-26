import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'package:han1me_win_plus/src/core/app_motion.dart';
import 'package:han1me_win_plus/src/core/spring_motion.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controls.dart';
import 'package:han1me_win_plus/src/features/shared/app_toast.dart';
import 'package:han1me_win_plus/src/features/shared/motion_widgets.dart';

Widget _wrap(Widget child, {bool disableAnimations = false}) => MediaQuery(
  data: MediaQueryData(disableAnimations: disableAnimations),
  child: MaterialApp(home: Scaffold(body: Center(child: child))),
);

void main() {
  group('丝滑流体曲线数学契约（零过冲单调）', () {
    test('glide / silk / snappy / bouncy / gentle 起点为 0、终点为 1 且全程单调零过冲', () {
      for (final curve in [
        AppMotion.glide,
        AppMotion.silk,
        AppSpring.snappy,
        AppSpring.bouncy,
        AppSpring.gentle,
      ]) {
        expect(curve.transform(0), closeTo(0, 1e-9));
        expect(curve.transform(1), closeTo(1, 1e-9));
        var prev = 0.0;
        for (var i = 1; i <= 100; i++) {
          final v = curve.transform(i / 100);
          expect(v, greaterThanOrEqualTo(prev - 1e-9));
          expect(v, lessThanOrEqualTo(1.0 + 1e-9));
          prev = v;
        }
      }
    });
  });

  group('RollingNumber 逐位数字滚筒', () {
    testWidgets('数字变动时滚筒过渡到位并保持无障碍标签一致', (tester) async {
      final count = ValueNotifier<String>('60');
      addTearDown(count.dispose);
      await tester.pumpWidget(
        _wrap(
          ValueListenableBuilder<String>(
            valueListenable: count,
            builder: (_, text, _) => RollingNumber(text: text),
          ),
        ),
      );
      expect(find.bySemanticsLabel('60'), findsOneWidget);

      count.value = '61';
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      // 动画中途也保持单个目标文本，兼容单帧查找与读屏。
      expect(find.text('61'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('61'), findsOneWidget);
      expect(find.bySemanticsLabel('61'), findsOneWidget);
    });

    testWidgets('减少动画模式下直接渲染普通静态文本', (tester) async {
      await tester.pumpWidget(
        _wrap(const RollingNumber(text: '417'), disableAnimations: true),
      );
      expect(find.text('417'), findsOneWidget);
    });
  });

  group('SettingsSwitch / SettingsSegments / SettingsSlider 交互升级', () {
    testWidgets('SettingsSwitch 支持点击拨动与挤压物理反馈', (tester) async {
      var on = false;
      await tester.pumpWidget(
        _wrap(
          StatefulBuilder(
            builder: (context, setState) => SettingsSwitch(
              value: on,
              onChanged: (next) => setState(() => on = next),
            ),
          ),
        ),
      );
      expect(on, isFalse);
      await tester.tap(find.byType(SettingsSwitch));
      await tester.pumpAndSettle();
      expect(on, isTrue);
    });

    testWidgets('SettingsSegments 切换选项时滑块胶囊平滑追踪新选中项', (tester) async {
      var selected = 'a';
      await tester.pumpWidget(
        _wrap(
          StatefulBuilder(
            builder: (context, setState) => SettingsSegments<String>(
              value: selected,
              options: const [
                ('a', '选项一', Symbols.home_rounded),
                ('b', '较长的选项二', Symbols.star_rounded),
              ],
              onChanged: (next) => setState(() => selected = next),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('较长的选项二'));
      await tester.pumpAndSettle();
      expect(selected, 'b');
    });

    testWidgets('SettingsSlider 保持原生 Slider 可控并响应拖动', (tester) async {
      var val = 0.5;
      await tester.pumpWidget(
        _wrap(
          StatefulBuilder(
            builder: (context, setState) => SettingsSlider(
              value: val,
              label: '${(val * 100).round()}%',
              onChanged: (next) => setState(() => val = next),
            ),
          ),
        ),
      );
      expect(find.byType(Slider), findsOneWidget);
      await tester.drag(find.byType(Slider), const Offset(80, 0));
      await tester.pumpAndSettle();
      expect(val, greaterThan(0.5));
    });
  });

  group('通用微交互原语', () {
    testWidgets('AnimatedCheckmark、AnimatedLoadingLabel、PulseOnChange 与 InteractiveDropzone 渲染稳定', (
      tester,
    ) async {
      var active = false;
      var loading = false;
      var tapped = false;
      var shake = 0;
      await tester.pumpWidget(
        _wrap(
          StatefulBuilder(
            builder: (context, setState) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                PulseOnChange(
                  active: active,
                  child: AnimatedCheckmark(
                    visible: active,
                    icon: Symbols.check_rounded,
                  ),
                ),
                AnimatedLoadingLabel(
                  loading: loading,
                  child: const Text('测速'),
                ),
                ShakeOnTrigger(
                  trigger: shake,
                  child: InteractiveDropzone(
                    icon: Symbols.upload_file_rounded,
                    title: '选择本地图片',
                    subtitle: '支持 JPG / PNG / GIF',
                    actionLabel: '浏览',
                    onTap: () => setState(() {
                      active = !active;
                      loading = !loading;
                      tapped = true;
                      shake++;
                    }),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      await tester.tap(find.text('选择本地图片'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(tapped, isTrue);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      // 切回非加载态避免 CircularProgressIndicator 无限动画阻断 pumpAndSettle。
      await tester.tap(find.text('选择本地图片'));
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('AppToast 原地更新文案不重叠加且按时消失', (tester) async {
      late BuildContext saved;
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (ctx) {
              saved = ctx;
              return const SizedBox.square(dimension: 40);
            },
          ),
        ),
      );
      showAppToast(saved, '第一条', icon: Symbols.check_rounded);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('第一条'), findsOneWidget);

      showAppToast(saved, '第二条更长的新提示', icon: Symbols.favorite_rounded);
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('第一条'), findsNothing);
      expect(find.text('第二条更长的新提示'), findsOneWidget);

      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('第二条更长的新提示'), findsNothing);
    });

    testWidgets('AppToast 退场动画中途被复用时不会被旧 _hide 误销毁', (tester) async {
      late BuildContext saved;
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (ctx) {
              saved = ctx;
              return const SizedBox.square(dimension: 40);
            },
          ),
        ),
      );
      showAppToast(saved, '旧提示');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('旧提示'), findsOneWidget);

      // 等到 toastHold（1700ms）触发 _hide 进入 reverse 退场动画中途。
      await tester.pump(const Duration(milliseconds: 1700));
      await tester.pump(const Duration(milliseconds: 40));

      // 退场动画尚未播完时复用同一 Toast，新提示必须稳稳显示而非瞬间被销毁。
      showAppToast(saved, '退场中途的新提示');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('退场中途的新提示'), findsOneWidget);

      // 等新计时周期结束后自然消失。
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('退场中途的新提示'), findsNothing);
    });
  });
}
