// 回归：阅读器必须盖在应用外壳之上。
//
// 实测故障：openComicReader 用 Navigator.of(context) 取「最近的」Navigator，
// 从缓存页 / 书架 / 阅读 tab 打开时那是 AppShell 的 branch —— 阅读器被套进外壳，
// 顶部主导航（主页/新番/…/签到）一直留在屏幕上，沉浸页被挤成一条。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/domain/models/comic.dart';
import 'package:han1me_win_plus/src/features/comics/comic_pages.dart'
    show ComicReaderPage, openComicReader;

const _shellMarker = 'SHELL_NAV_MARKER';

ComicDetail get _comic => const ComicDetail(
      id: 'nav1',
      title: '外壳测试漫画',
      coverUrl: '',
      pageCount: 2,
      tags: [],
      imageUrls: ['a', 'b'],
      chapters: [
        ComicChapter(id: 'c1', number: '1', title: '第1章', language: '', pages: 2),
      ],
      currentChapterId: 'c1',
    );

void main() {
  testWidgets('从嵌套 Navigator 打开阅读器时，阅读器盖住整个外壳', (tester) async {
    // 复刻 AppShell 的结构：外壳里有一个自己的 Navigator（branch），
    // 页面上的按钮就在这个内层 Navigator 里。
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Column(
        children: [
          const Text(_shellMarker),
          Expanded(
            child: Navigator(
              onGenerateRoute: (settings) => MaterialPageRoute<void>(
                builder: (pageContext) => Center(
                  child: TextButton(
                    onPressed: () => openComicReader(pageContext, _comic),
                    child: const Text('OPEN'),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ));
    expect(find.text(_shellMarker), findsOneWidget);

    await tester.tap(find.text('OPEN'));
    // _restore 是串行三个超时（800ms + 800ms + 2s），推足时间让它们全部走完，
    // 否则测试结束时会报「Timer is still pending」。不用 pumpAndSettle：
    // 阅读器有持续的帧动画会把它拖到超时。
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(seconds: 1));

    expect(find.byType(ComicReaderPage), findsOneWidget);
    // 关键：push 到了 root navigator，外壳那一行已经被盖住。
    expect(find.text(_shellMarker), findsNothing,
        reason: '阅读器push到了内层Navigator，外壳会残留在顶部');

    // 收尾：把阅读器 pop 掉并跑完剩余定时器，避免脏帧留到下一个测试。
    await tester.pump(const Duration(seconds: 2));
  });
}