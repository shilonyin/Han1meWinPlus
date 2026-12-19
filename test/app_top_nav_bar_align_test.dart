// 回归测试：顶部导航栏的内容行，要与右上角的窗口按钮处在同一水平线上。
//
// 定稿：导航栏 64 高（与参考实现的 `--bar-h: 64px` 一致），内容行在栏里垂直居中
// （上下各留 12px）；窗口按钮与导航栏等高（46×64），贴顶、图标居中。
// 两边的中心都落在距顶 32px，同一条水平线。
//
// 早先定的是 48（上下各留 4px）。当时不取 64 的理由是「按钮与栏等高时悬停高亮会被
// 拉成竖长方形」—— 那是高亮铺满整块按钮时的观感；悬停底改成 32px 的圆之后，
// 按钮本身只是点击区域，64 高不再有这个问题。
//
// 这里守住：各元素与窗口按钮图标对齐；上下留白相等；间距不变；不同宽度与窄屏
// 形态下都对齐、不溢出。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/core/window_chrome.dart';
import 'package:han1me_win_plus/src/data/local/download_repository.dart';
import 'package:han1me_win_plus/src/domain/models/account.dart';
import 'package:han1me_win_plus/src/domain/models/download.dart';
import 'package:han1me_win_plus/src/features/account/account_controller.dart';
import 'package:han1me_win_plus/src/features/navigation/app_shell.dart';
import 'package:han1me_win_plus/src/features/navigation/account_avatar_button.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';
import 'package:han1me_win_plus/src/features/window/app_title_bar.dart';

/// 固定返回一份设置的替身：不读盘、不碰网络；关闭系统标题栏，走应用自己的窗口按钮。
class _StubSettings extends SettingsController {
  @override
  Future<AppSettings> build() async => const AppSettings(useSystemTitleBar: false);
}

/// 可手动推新状态的下载控制器替身，用于验证进度刷新不触发顶栏重建。
class _StubDownload extends DownloadController {
  _StubDownload(this._initial);

  final DownloadState _initial;

  @override
  Future<DownloadState> build() async => _initial;

  void emit(DownloadState next) => state = AsyncData(next);
}

/// 账号数据一直不返回：导航栏右上角的头像走「未登录」的样子。
class _StubAccount extends AccountController {
  final _never = Completer<Account?>();
  @override
  Future<Account?> build() => _never.future;
}

/// 顶部导航栏的高度：内容区顶部让出的就是它。
const _navBarHeight = 64.0;

/// 导航栏里最高的元素（图标按钮、导航项）的高度，也就是内容行的高度。
const _navRowHeight = 40.0;

/// 单个窗口按钮的尺寸（宽 46、高 64），三个一组。
const _buttonWidth = 46.0;
const _buttonHeight = 64.0;

/// 导航栏上的六个导航项（「关注」「观看历史」已从顶部导航去掉）。
const _labels = ['主页', '新番', '里番', '泡面番', '阅读', '签到'];

/// 复刻「顶部导航栏 + 右上角窗口按钮」的叠放：导航栏贴窗口最上沿，窗口按钮浮在最上层。
Widget _host() => ProviderScope(
  overrides: [
    settingsProvider.overrideWith(_StubSettings.new),
    accountProvider.overrideWith(_StubAccount.new),
  ],
  child: MaterialApp(
    locale: const Locale('zh'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    builder: (context, child) =>
        AppWindowFrame(child: child ?? const SizedBox()),
    home: Scaffold(
      body: Stack(
        children: const [
          Positioned(top: 0, left: 0, right: 0, child: AppTopNavBar(overlay: true)),
        ],
      ),
    ),
  ),
);

Future<void> _useViewport(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

double _centerY(WidgetTester tester, Finder finder) => tester.getCenter(finder).dy;

/// 导航项整体（带下划线的那一块）。
///
/// 导航项为了「悬停只提亮文字、不画底」改用了 GestureDetector + MouseRegion，
/// 不再是 InkWell；这里按可点击的 GestureDetector 找。
Finder _navItem(String label) =>
    find.ancestor(of: find.text(label), matching: find.byType(GestureDetector)).first;

/// [knownNarrowOverflow]：比窗口最小尺寸还窄时，顶栏一行放不下、向右溢出。真实窗口缩不到
/// 这么窄（见 WindowChrome.minimumClientSize），置 true 时只要求「除了这条溢出之外没有别的异常」。
Future<void> _expectAligned(WidgetTester tester, Size viewport, {bool knownNarrowOverflow = false}) async {
  await _useViewport(tester, viewport);
  await tester.pumpWidget(_host());
  await tester.pump();

  final buttonIcon = _centerY(tester, find.byIcon(Symbols.close_rounded));
  final buttons = tester.getRect(find.byType(WindowTitleControls));
  expect(buttons.top, 0, reason: '窗口按钮贴顶');
  expect(buttons.size, const Size(_buttonWidth * 3, _buttonHeight), reason: '按钮与导航栏等高：46×64');
  expect(
    tester.getSize(find.byType(AppTopNavBar)).height,
    _navBarHeight,
    reason: '导航栏 64 高，与窗口按钮等高',
  );
  expect(buttonIcon, _navBarHeight / 2, reason: '按钮图标在等高按钮的垂直中心');

  // 与窗口按钮图标同一条线的：搜索框文字、下载、头像、设置齿轮。
  for (final finder in [
    find.text('搜索视频、作者、标签…'),
    find.byIcon(Symbols.download_rounded),
    find.byIcon(Symbols.person_rounded),
  ]) {
    expect(
      _centerY(tester, finder),
      closeTo(buttonIcon, .01),
      reason: '${finder.toString()} 要和窗口按钮图标在同一水平线上',
    );
  }

  // 导航项整体与按钮图标同一条线，上下留白相等：不挤在窗口顶边。
  for (final label in _labels) {
    final item = tester.getRect(_navItem(label));
    expect(item.center.dy, closeTo(buttonIcon, .5), reason: '「$label」这一项要和窗口按钮图标同线');
    expect(
      item.top,
      closeTo((_navBarHeight - _navRowHeight) / 2, .5),
      reason: '「$label」上方留白等于下方留白，各 \${((_navBarHeight - _navRowHeight) / 2).toStringAsFixed(0)}px',
    );
    // 导航文字本身在导航项里略偏上（下面给选中下划线留了位置），这是原有布局。
    final text = _centerY(tester, find.text(label));
    expect(
      text,
      inInclusiveRange(buttonIcon - 4, buttonIcon),
      reason: '「$label」的文字与按钮图标的高差不超过一行下划线留白',
    );
  }

  final error = tester.takeException();
  if (knownNarrowOverflow) {
    expect(
      error,
      isA<FlutterError>().having((e) => e.toString(), 'text', contains('overflowed')),
      reason: '窄屏下顶栏放不下是已知问题；除此之外不该有别的异常',
    );
  } else {
    expect(error, isNull, reason: '不得出现布局溢出');
  }
}

void main() {
  setUp(() {
    WindowChrome.visible.value = true;
    WindowChrome.windowButtonsVisible.value = true;
    WindowChrome.pipMode.value = false;
  });

  for (final viewport in [
    const Size(1600, 900),
    const Size(1000, 700),
    const Size(2560, 1400),
  ]) {
    testWidgets('窗口 ${viewport.width.toStringAsFixed(0)}×${viewport.height.toStringAsFixed(0)}：导航内容居中，与窗口按钮同线', (
      tester,
    ) async {
      await _expectAligned(tester, viewport);
      // 水平间距不变：导航栏右侧仍给窗口按钮留出 150，设置齿轮不会被按钮压住。
      // 设置入口已收进头像菜单，头像成了右侧最后一个元素：它要在窗口按钮左侧、不被遮挡。
      final avatar = tester.getRect(find.byType(AccountAvatarButton));
      expect(
        viewport.width - avatar.right,
        greaterThan(_buttonWidth * 3),
        reason: '头像要在窗口按钮左侧，不被遮挡',
      );
      // 「关注」「观看历史」不再出现在顶部导航里。
      expect(find.text('关注'), findsNothing);
      expect(find.text('观看历史'), findsNothing);
      expect(find.byIcon(Symbols.history_rounded), findsNothing);
    });
  }

  testWidgets('窄屏 520×800：导航内容同样与窗口按钮同线', (tester) async {
    await _expectAligned(tester, const Size(520, 800), knownNarrowOverflow: true);
  });

  testWidgets('搜索框、下载、头像三者等距，不挨在一起', (tester) async {
    await _useViewport(tester, const Size(1600, 900));
    await tester.pumpWidget(_host());
    await tester.pump();
    final search = tester.getRect(find.ancestor(
      of: find.text('搜索视频、作者、标签…'),
      matching: find.byType(Container),
    ).first);
    // 图标本身 20 宽，落在 40 宽的按钮正中；头像是 40 宽的圆。
    final icon = tester.getRect(find.byIcon(Symbols.download_rounded));
    final avatar = tester.getRect(find.byType(AccountAvatarButton));
    final searchToIcon = icon.left - search.right;
    final iconToAvatar = avatar.left - icon.right;
    expect(
      searchToIcon,
      closeTo(iconToAvatar, .5),
      reason: '搜索框、下载、头像三者等距（按看得见的图形之间算）',
    );
    // 盒子间距是 6，图标在按钮里居中。可见间距随主题的视觉密度变：默认主题下
    // 按钮 40 宽是 16；实机按钮 32 宽时是 12。所以只要求不小于实机那一档。
    expect(searchToIcon, greaterThanOrEqualTo(12), reason: '不挨在一起');
    // 盒子间距本身：搜索框到按钮、按钮到头像都是 6。
    final button = tester.getRect(
      find.ancestor(of: find.byIcon(Symbols.download_rounded), matching: find.byType(IconButton)).first,
    );
    expect(button.left - search.right, closeTo(6, .5));
    expect(avatar.left - button.right, closeTo(6, .5));
  });

  testWidgets('窄窗口（900 以下）右侧三个控件不加间距，头像不被推出窗口', (tester) async {
    await _useViewport(tester, const Size(520, 800));
    await tester.pumpWidget(_host());
    await tester.pump();
    final icon = tester.getRect(find.byIcon(Symbols.download_rounded));
    final avatar = tester.getRect(find.byType(AccountAvatarButton));
    // 下载按钮 40 宽、图标 20 宽居中：盒子之间没有间距时露出来的是 10。
    expect(avatar.left - icon.right, closeTo(10, .5));
    expect(
      tester.takeException(),
      isA<FlutterError>().having((e) => e.toString(), 'text', contains('overflowed')),
      reason: '窄屏下顶栏放不下是已知问题；除此之外不该有别的异常',
    );
  });

  testWidgets('窗口缩到最小尺寸时顶栏是完整的：不溢出、导航项不用滚动就全部可见', (tester) async {
    // 窗口缩不到比 WindowChrome.minimumClientSize 更小，所以 520 宽那种溢出
    // （头像被窗口按钮压住）在真实窗口里已经到不了。这里反过来守住「下限够用」：
    // 在最小尺寸下顶栏必须是完整的。下限调小、或顶栏变宽，这条会先红。
    await _expectAligned(tester, WindowChrome.minimumClientSize);
    final avatar = tester.getRect(find.byType(AccountAvatarButton));
    expect(
      WindowChrome.minimumClientSize.width - avatar.right,
      greaterThan(_buttonWidth * 3),
      reason: '头像要在窗口按钮左侧，不被遮挡',
    );

    // 导航段是横向可滚动的，放不下时不会报溢出、只是把后面几项藏起来，
    // 所以要量：滚动视口至少和内容一样宽。
    final scroller = find.descendant(
      of: find.byType(AppTopNavBar),
      matching: find.byType(SingleChildScrollView),
    );
    final items = find.descendant(of: scroller, matching: find.byType(Row));
    expect(
      tester.getSize(scroller).width,
      greaterThanOrEqualTo(tester.getSize(items).width),
      reason: '窗口最小时六个导航项要全部露出，不用横向滚动才点得到',
    );

    // 最短边不到 600 时外壳会收起顶栏改用抽屉（见 AppShell）。
    // 下限必须不小于它，否则窗口缩到最小顶栏就没了。
    expect(
      WindowChrome.minimumClientSize.shortestSide,
      greaterThanOrEqualTo(600),
      reason: '最小尺寸下最短边不足 600，外壳会切到抽屉形态、收起顶栏',
    );
  });

  testWidgets('后台下载进度频繁变化但进行中数量不变时，AppTopNavBar 零重建', (tester) async {
    await _useViewport(tester, const Size(1600, 900));
    DownloadTask makeTask(double progress, int bytes) => DownloadTask(
      id: 't-1',
      videoCode: '1001',
      title: '测试影片',
      groupIds: const {'default'},
      quality: '1080P',
      status: DownloadStatus.downloading,
      progress: progress,
      downloadedBytes: bytes,
      totalBytes: 100000,
      speedBytesPerSecond: 4096,
      createdAt: 1,
      updatedAt: 1,
    );
    final stubDownload = _StubDownload(
      DownloadState(tasks: [makeTask(0.1, 10000)]),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWith(_StubSettings.new),
          accountProvider.overrideWith(_StubAccount.new),
          downloadProvider.overrideWith(() => stubDownload),
        ],
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(
            body: Stack(
              children: [
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: AppTopNavBar(overlay: true),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('1'), findsOneWidget, reason: '显示 1 个进行中任务角标');

    var navBarRebuilds = 0;
    final previousHook = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (Element element, bool builtOnce) {
      if (element.widget is AppTopNavBar) navBarRebuilds++;
      previousHook?.call(element, builtOnce);
    };
    addTearDown(() => debugOnRebuildDirtyWidget = previousHook);

    // 模拟下载进度连续更新 5 次，活跃任务数仍为 1。
    for (var i = 2; i <= 6; i++) {
      stubDownload.emit(DownloadState(tasks: [makeTask(i * 0.1, i * 10000)]));
      await tester.pump();
    }
    expect(navBarRebuilds, 0, reason: '下载进度变动但不增减任务数时顶栏不应重建');

    // 任务完成后进行中数量变为 0，顶栏应精确重建一次并移除角标。
    stubDownload.emit(
      DownloadState(
        tasks: [
          DownloadTask(
            id: 't-1',
            videoCode: '1001',
            title: '测试影片',
            groupIds: const {'default'},
            quality: '1080P',
            status: DownloadStatus.completed,
            progress: 1.0,
            downloadedBytes: 100000,
            totalBytes: 100000,
            createdAt: 1,
            updatedAt: 2,
          ),
        ],
      ),
    );
    await tester.pump();
    expect(navBarRebuilds, 1);
    expect(find.text('1'), findsNothing);
  });
}
