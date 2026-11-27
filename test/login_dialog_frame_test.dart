// 回归测试：登录对话框的外壳。
//
// 照 YumeZone 的登录弹窗：圆角面板浮在页面上，左栏是标题、说明和登录区，右栏是插图
// 加品牌字标，右上角有关闭按钮。窄屏下收成单栏。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/app_radius.dart';
import 'package:han1me_win_plus/src/features/account/login_dialog_frame.dart';

const _title = '登录';
const _subtitle = '用站点账号登录后即可同步收藏与观看记录';
const _notice = '下方打开的是站点的登录页，登录成功后会自动返回。';
const _footnote = '登录信息只保存在本机，不会上传到除站点以外的任何地方';

/// 复刻登录对话框的样子：登录区用一块带字的色块代替内嵌网页。
Widget _host({Widget? art, VoidCallback? onClose, Brightness brightness = Brightness.dark}) => MaterialApp(
      theme: appTheme(null, const Color(0xffb3265a), brightness: brightness),
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: LoginDialogFrame(
          title: _title,
          subtitle: _subtitle,
          notice: _notice,
          footnote: _footnote,
          onClose: onClose,
          art: art,
          loginArea: Container(color: Colors.red, alignment: Alignment.center, child: const Text('登录区')),
          actions: const [TextButton(onPressed: null, child: Text('确定')), TextButton(onPressed: null, child: Text('手动录入 Cookies'))],
        ),
      ),
    );

Future<void> _use(WidgetTester tester, Widget widget, Size viewport) async {
  tester.view.physicalSize = viewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(widget);
  await tester.pumpAndSettle();
}

Rect _r(WidgetTester tester, Finder f) => tester.getRect(f);

/// 放登录区的那块区域（一块红色色块）。
Finder get _area => find.byWidgetPredicate((w) => w is Container && w.color == Colors.red).first;

/// 对话框面板：标题所在的那个 Material。
Finder _panel(WidgetTester tester) => find.ancestor(of: find.text(_title), matching: find.byType(Material)).first;

Finder get _close => find.byIcon(Symbols.close_rounded);

void main() {
  testWidgets('宽屏：对话框 960×760，左栏略宽于右栏', (tester) async {
    await _use(tester, _host(), const Size(1600, 900));
    final panel = _r(tester, _panel(tester));
    expect(panel.size, const Size(960, 760), reason: '宽屏下填满最大尺寸：留出足够高度，站点的登录按钮才不用滚动就看得见');
    expect(panel.center.dx, 800);
    expect(panel.center.dy, 450);
    final area = _r(tester, _area);
    final tagline = _r(tester, find.text('发现 · 追番 · 管理'));
    final formWidth = area.right + 36 - panel.left;
    final sideWidth = panel.right - (panel.left + formWidth);
    expect(formWidth / sideWidth, closeTo(11 / 9, .02), reason: '左栏与右栏十一比九，接近参考图的一比一');
    expect(tagline.left, greaterThan(area.right), reason: '标语在右栏里');
    final shape = tester.widget<Material>(_panel(tester)).shape;
    expect(shape, isA<RoundedRectangleBorder>().having((s) => s.borderRadius, 'radius', BorderRadius.circular(AppRadius.xl)));
    expect(tester.takeException(), isNull);
  });

  testWidgets('左栏自上而下：标题、说明、提示、登录区、小字、文字按钮', (tester) async {
    await _use(tester, _host(), const Size(1600, 900));
    double top(String text) => _r(tester, find.text(text)).top;
    expect(top(_title), lessThan(top(_subtitle)));
    expect(top(_subtitle), lessThan(top(_notice)));
    expect(top(_notice), lessThan(_r(tester, _area).top));
    expect(_r(tester, _area).bottom, lessThan(top(_footnote)));
    expect(top(_footnote), lessThan(top('确定')));
    expect(top('确定'), top('手动录入 Cookies'), reason: '两个文字按钮排在同一行');
    expect(_r(tester, find.text('确定')).left, closeTo(_r(tester, find.text(_title)).left, 1), reason: '按钮文字与标题落在同一条左缘');
    expect(_r(tester, find.text('手动录入 Cookies')).left - _r(tester, find.text('确定')).right, greaterThanOrEqualTo(20), reason: '两个按钮之间留出间隔');
    expect(top('确定') - _r(tester, _area).bottom, lessThan(96), reason: '登录区下面不要留大片空白');
  });

  testWidgets('关闭按钮在右栏右上角，点它会回调', (tester) async {
    var closed = 0;
    await _use(tester, _host(onClose: () => closed++), const Size(1600, 900));
    final panel = _r(tester, _panel(tester));
    final center = _r(tester, _close).center;
    expect(panel.right - center.dx, closeTo(30, 1), reason: '距右缘 12 内边距加按钮半径');
    expect(center.dy - panel.top, closeTo(30, 1), reason: '距上缘 12 内边距加按钮半径');
    await tester.tap(_close);
    await tester.pumpAndSettle();
    expect(closed, 1);
  });

  testWidgets('有插图时右栏用插图', (tester) async {
    await _use(tester, _host(art: const ColoredBox(color: Colors.green, child: Center(child: Text('插图')))), const Size(1600, 900));
    final art = _r(tester, find.text('插图'));
    expect(art.left, greaterThan(_r(tester, _area).right));
    expect(find.text('发现 · 追番 · 管理'), findsNothing, reason: '品牌面板让位给插图');
  });

  testWidgets('窄屏 520×800：收成单栏，高度占满到上限，关闭按钮仍在右上角', (tester) async {
    await _use(tester, _host(), const Size(520, 800));
    final panel = _r(tester, _panel(tester));
    expect(panel.size, const Size(472, 752), reason: '只留 24 一圈边距，高度占满到上限 760 之内');
    expect(panel.height, lessThanOrEqualTo(760));
    expect(find.text('发现 · 追番 · 管理'), findsNothing, reason: '窄屏不放右栏');
    expect(_r(tester, _area).width, greaterThan(380), reason: '登录区占满单栏');
    final center = _r(tester, _close).center;
    expect(panel.right - center.dx, closeTo(30, 1));
    expect(center.dy - panel.top, closeTo(30, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('矮窗口 1000×560：对话框压矮后内容仍完整、不溢出', (tester) async {
    await _use(tester, _host(), const Size(1000, 560));
    final panel = _r(tester, _panel(tester));
    expect(panel.height, 536, reason: '560 减上下各 12：矮窗口只留一圈窄边');
    expect(find.byIcon(Symbols.person_rounded), findsNothing, reason: '矮窗口收掉顶部的图标块，把高度让给登录区');
    expect(_r(tester, _area).height, greaterThan(120), reason: '登录区被压缩但仍然可用');
    expect(tester.takeException(), isNull);
  });
}
