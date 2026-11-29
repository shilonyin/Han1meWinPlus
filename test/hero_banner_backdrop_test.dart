// Hero 背景的两种铺法：默认铺满（主页横版大图）；海报区模式只占右侧一块（竖版封面）。
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/features/shared/app_image_cache.dart';
import 'package:han1me_win_plus/src/features/shared/hero_banner_backdrop.dart';

Future<void> _pump(WidgetTester tester, {double? posterFraction}) async {
  tester.view.physicalSize = const Size(1000, 500);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        // 红色占位当「封面」，蓝色当页面底色：羽化对不对，看每个点的混色。
        body: Center(
          child: RepaintBoundary(
            key: _canvas,
            child: SizedBox(
              width: 800,
              height: 400,
              child: HeroBannerBackdrop(
                imageUrl: '',
                background: Colors.blue,
                showMask: false,
                posterFraction: posterFraction,
                fallback: const ColoredBox(color: Colors.red),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  // 占位图同步渲染；这里不去等任何网络图片。
  await tester.pump();
}

const _canvas = Key('canvas');

/// 读取画布上一个点的颜色；坐标相对那张 800×400 的画布。
Future<Color> _pixel(WidgetTester tester, Offset at) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_canvas),
  );
  final image = (await tester.runAsync(boundary.toImage))!;
  final bytes = (await tester.runAsync(
    () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
  ))!;
  final offset = (at.dy.floor() * image.width + at.dx.floor()) * 4;
  final view = bytes.buffer.asUint8List();
  return Color.fromARGB(
    view[offset + 3],
    view[offset],
    view[offset + 1],
    view[offset + 2],
  );
}

/// 两个颜色各分量相差不超过 [tolerance]（0–255）。
bool _close(Color a, Color b, {int tolerance = 3}) =>
    (a.r - b.r).abs() <= tolerance / 255 &&
    (a.g - b.g).abs() <= tolerance / 255 &&
    (a.b - b.b).abs() <= tolerance / 255;

/// 断言用的匹配器：读出来的那个点就是这个颜色。
Matcher _near(Color expected, {int tolerance = 3}) => predicate(
  (actual) => actual is Color && _close(actual, expected, tolerance: tolerance),
  '接近 $expected',
);

void main() {
  Rect imageRect(WidgetTester tester) =>
      tester.getRect(find.byType(AppCachedNetworkImage));

  testWidgets('默认铺满整块：图片宽高等于容器', (tester) async {
    await _pump(tester);
    expect(imageRect(tester), const Rect.fromLTWH(100, 50, 800, 400));
  });

  testWidgets('海报区模式：图片只占右侧、右缘贴齐、高度不变', (tester) async {
    await _pump(tester, posterFraction: .5);
    final rect = imageRect(tester);
    expect(rect.width, closeTo(400, .5), reason: '占容器宽度的一半');
    expect(rect.right, closeTo(900, .5), reason: '贴齐容器右缘');
    expect(rect.height, closeTo(400, .5));
    expect(rect.left, greaterThan(450), reason: '左边留给文案，不压在图上');
  });

  testWidgets('换一个比例，图片宽度跟着变', (tester) async {
    await _pump(tester, posterFraction: .4);
    expect(imageRect(tester).width, closeTo(320, .5));
  });

  testWidgets('羽化贴在海报左缘：左端是纯底色，向右逐渐露出画面，右半张不被动', (tester) async {
    await _pump(tester, posterFraction: .5);
    const background = Colors.blue;
    const picture = Colors.red;
    const midY = 200.0; // 画布中线
    // 海报区从画布 x=400 起、到 800 止；羽化带占它左边四成，即 400–560。
    expect(await _pixel(tester, const Offset(390, midY)), _near(background));
    expect(
      await _pixel(tester, const Offset(402, midY)),
      _near(background),
      reason: '海报左缘没有硬边，起点就是纯底色',
    );
    final blend = await _pixel(tester, const Offset(480, midY));
    expect(blend.r, greaterThan(.2), reason: '羽化带中段已经露出一点画面');
    expect(blend.b, greaterThan(.2), reason: '羽化带中段还压着一层底色');
    expect(
      await _pixel(tester, const Offset(700, midY)),
      _near(picture),
      reason: '羽化带以右是完整画面',
    );
    expect(
      await _pixel(tester, const Offset(795, midY)),
      _near(picture),
      reason: '右缘不被动过：羽化贴的是海报左缘，不是容器右缘',
    );
  });
}
