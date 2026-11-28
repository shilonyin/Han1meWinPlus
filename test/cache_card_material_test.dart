// 回归：卡片上的 InkWell 必须有 Material 祖先。
//
// 实测故障：下载页网格卡直接 InkWell（无 Material），鼠标一悬停就走
// _InkResponseState.updateHighlight → Material.of(context)，release 下
// controller! 抛 Null check operator used on a null value，日志里刷屏。
// 主页卡早就为此包了一层透明 Material（video_card.dart 有注释），
// 缓存卡漏了这一步。这里把每张卡单独挂在裸 MaterialApp 下（无 Scaffold），
// 逼出「卡片自己必须带 Material」这条约束。
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/domain/models/download.dart';
import 'package:han1me_win_plus/src/features/cache/cache_cards.dart';
import 'package:han1me_win_plus/src/features/shared/underline_tab_strip.dart';

Widget _bare(Widget child) => ProviderScope(
      child: MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Center(child: SizedBox(width: 240, child: child)),
      ),
    );

const _task = DownloadTask(
  id: 't1',
  videoCode: 'v1',
  title: '测试视频',
  groupIds: {'default'},
  quality: '1080p',
  status: DownloadStatus.completed,
  progress: 1,
  downloadedBytes: 1024,
  totalBytes: 1024,
  createdAt: 0,
  updatedAt: 0,
);

/// 鼠标真的移到卡片中心再推一帧：只有 hover 才会走 updateHighlight → Material.of。
Future<void> _hover(WidgetTester tester, Finder target) async {
  final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await gesture.addPointer(location: Offset.zero);
  addTearDown(gesture.removePointer);
  await gesture.moveTo(tester.getCenter(target));
  await tester.pump();
}

void main() {
  testWidgets('CacheGridCard 悬停不抛 Material.of 空值异常', (tester) async {
    await tester.pumpWidget(_bare(CacheGridCard(
      title: '测试卡',
      statusLabel: '已完成',
      onTap: () {},
    )));
    await tester.pump();
    await _hover(tester, find.byType(CacheGridCard));
    expect(tester.takeException(), isNull);
  });

  testWidgets('CacheVideoCard 悬停不抛 Material.of 空值异常', (tester) async {
    await tester.pumpWidget(_bare(CacheVideoCard(task: _task, onTap: () {})));
    await tester.pump();
    await _hover(tester, find.byType(CacheVideoCard));
    expect(tester.takeException(), isNull);
  });

  testWidgets('CacheFolderCard 悬停不抛 Material.of 空值异常', (tester) async {
    await tester.pumpWidget(_bare(CacheFolderCard(
      group: DownloadGroup(id: 'default', name: '合集', createdAt: 0),
      tasks: const [_task],
      onTap: () {},
    )));
    await tester.pump();
    await _hover(tester, find.byType(CacheFolderCard));
    expect(tester.takeException(), isNull);
  });

  testWidgets('UnderlineTab 悬停不抛 Material.of 空值异常', (tester) async {
    await tester.pumpWidget(_bare(UnderlineTab(
      label: '全部',
      selected: true,
      onTap: () {},
    )));
    await tester.pump();
    await _hover(tester, find.byType(UnderlineTab));
    expect(tester.takeException(), isNull);
  });
}