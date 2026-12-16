import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/data/local/comic_download_repository.dart';
import 'package:han1me_win_plus/src/data/local/download_repository.dart';
import 'package:han1me_win_plus/src/domain/models/download.dart';
import 'package:han1me_win_plus/src/features/cache/cache_folder_page.dart';
import 'package:han1me_win_plus/src/features/cache/cache_page.dart';

/// 用固定数据顶掉真实的 [DownloadController]（它要读设置、建目录、扫磁盘）。
///
/// 任务都不带封面地址，卡片就不会去碰网络图片；这里验的是布局与分组聚合。
class _FakeController extends DownloadController {
  _FakeController(this._state);

  final DownloadState _state;

  @override
  Future<DownloadState> build() async => _state;
}

const _seriesA = 'ピュアホリック ～純潔乙女と婚姻カンケイ!?～THE ANIMATION';
const _seriesB = '人付き合いが苦手な亡人少女さんと呪いの指輪';

DownloadTask _task({
  required String id,
  required DownloadStatus status,
  Set<String> groupIds = const {},
  int totalBytes = 0,
  int createdAt = 0,
}) => DownloadTask(
  id: id,
  videoCode: id,
  title: '作品 $id',
  groupIds: groupIds,
  quality: '1080',
  status: status,
  progress: .4,
  downloadedBytes: totalBytes ~/ 2,
  totalBytes: totalBytes,
  createdAt: createdAt,
  updatedAt: createdAt,
);

final _state = DownloadState(
  groups: const [
    DownloadGroup(id: 'default', name: 'Cached', createdAt: 0),
    DownloadGroup(id: 'a', name: _seriesA, createdAt: 1),
    DownloadGroup(id: 'b', name: _seriesB, createdAt: 2),
  ],
  tasks: [
    // 系列 A 两集已下完 -> 聚成一张文件夹卡。
    _task(
      id: 'a1',
      status: DownloadStatus.completed,
      groupIds: {'a'},
      totalBytes: 100 * 1024 * 1024,
    ),
    _task(
      id: 'a2',
      status: DownloadStatus.completed,
      groupIds: {'a'},
      totalBytes: 200 * 1024 * 1024,
    ),
    // 系列 B 一集下完。
    _task(
      id: 'b1',
      status: DownloadStatus.completed,
      groupIds: {'b'},
      totalBytes: 50 * 1024 * 1024,
    ),
    // 没有分组的进默认组。
    _task(
      id: 'd1',
      status: DownloadStatus.completed,
      totalBytes: 10 * 1024 * 1024,
    ),
    // 进行中的。
    _task(
      id: 'p1',
      status: DownloadStatus.downloading,
      totalBytes: 400 * 1024 * 1024,
    ),
    _task(
      id: 'p2',
      status: DownloadStatus.paused,
      totalBytes: 400 * 1024 * 1024,
    ),
    _task(
      id: 'p3',
      status: DownloadStatus.queued,
      totalBytes: 400 * 1024 * 1024,
    ),
  ],
);

Widget _app({Size size = const Size(500, 900)}) => ProviderScope(
  overrides: [downloadProvider.overrideWith(() => _FakeController(_state))],
  child: MaterialApp(
    theme: appTheme(null, const Color(0xffb3265a), brightness: Brightness.dark),
    locale: const Locale('zh'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: const CachePage(),
  ),
);

Future<void> _pump(
  WidgetTester tester, {
  Size size = const Size(500, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  ComicDownloadStore.resetForTesting();
  await tester.pumpWidget(_app(size: size));
  await tester.pumpAndSettle();
}

Future<void> _showCached(WidgetTester tester) async {
  await tester.tap(find.text('已缓存'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('宽屏已缓存页可批量移动散集，取消不丢选择，切页清空', (tester) async {
    await _pump(tester, size: const Size(1360, 920));
    await _showCached(tester);
    await tester.tap(find.byTooltip('全选未分组视频'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('移动到分组'));
    await tester.pumpAndSettle();
    expect(find.byType(SimpleDialogOption), findsNWidgets(3));
    await tester.tapAt(const Offset(12, 12));
    await tester.pumpAndSettle();
    expect(find.byTooltip('移动到分组'), findsOneWidget);
    await tester.tap(find.text('下载中 3'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('移动到分组'), findsNothing);
  });

  testWidgets('新建分组可在首页直接打开编辑器', (tester) async {
    await _pump(tester, size: const Size(1360, 920));
    await _showCached(tester);
    await tester.tap(find.byTooltip('分组设置'));
    await tester.pumpAndSettle();
    expect(find.text('新建分组'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('分组内可选集移动并进入合并确认，对话框可正常取消', (tester) async {
    await _pump(tester, size: const Size(1360, 920));
    await _showCached(tester);
    await tester.tap(find.text(_seriesA));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全选'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('移动到分组'));
    await tester.pumpAndSettle();
    expect(find.byType(SimpleDialogOption), findsNWidgets(2));
    await tester.tapAt(const Offset(12, 12));
    await tester.pumpAndSettle();
    await tester.tap(find.text('分组设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('合并分组'));
    await tester.pumpAndSettle();
    expect(find.text('目标分组'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('取消')));
    await tester.pumpAndSettle();
    expect(find.text('目标分组'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  group('缓存页状态页签', () {
    testWidgets('顶部有「已缓存 / 下载中 / 本地媒体」三个页签（照 v6 设计稿），进行中数量写进标题', (
      tester,
    ) async {
      await _pump(tester);
      expect(find.text('已缓存'), findsOneWidget);
      // 3 条进行中（下载中 / 暂停 / 等待）。
      expect(find.text('下载中 3'), findsOneWidget);
    });

    testWidgets('已缓存页签按分组聚成文件夹卡，不把每一集摊开', (tester) async {
      await _pump(tester);
      await _showCached(tester);
      // 系列 A 有 2 集，聚合成一张卡：标题只出现一次。
      expect(find.text(_seriesA), findsOneWidget);
      expect(find.text(_seriesB), findsOneWidget);
      // 「N 个内容」角标说明这张卡里叠了几集。
      final l10n = AppLocalizations.of(tester.element(find.byType(CachePage)))!;
      // 封面网格卡右下角标「N 个内容」：系列 A 两集 → 2 个内容。
      expect(find.textContaining(l10n.folderContents(2)), findsOneWidget);
      // 系列 B（1 集的分组）与未归组的 d1 各是一张「1 个内容」的卡。
      expect(find.textContaining(l10n.folderContents(1)), findsNWidgets(2));
    });

    testWidgets('没有归组的影片单铺一张卡，不会被算进「全部」文件夹里重复一次', (tester) async {
      await _pump(tester);
      await _showCached(tester);
      // 默认分组在本应用里的语义是「全部任务」，不能当文件夹渲染 ——
      // 否则 d1 会既在文件夹里、又单独铺一张，网格上出现两张一样的卡。
      expect(find.text(_seriesA), findsOneWidget);
      expect(find.text('作品 d1'), findsOneWidget);
      // 「全部」这个组名不该作为文件夹标题出现。
      //
      // 注意断言的是**分组标题**而不是 `l10n.cachedDownloads`：后者是「已缓存」，
      // 与页签文案「已缓存」同形，一改成设计稿的短页签文案就会误判成找到了
      // （页签本来就在那儿）。默认组的名字看 `cachedDownloads` 的语义即可，
      // 这里直接按分组标题的形态找 —— 文件夹标题是「N 个内容」那套胶囊右上角
      // 的组名，最稳妥的判据是「全部」这个词不作为独立文案出现。
      expect(find.text('全部'), findsNothing);
    });

    testWidgets('切到「下载中」页签能看到未完成的任务', (tester) async {
      await _pump(tester);
      await tester.tap(find.text('下载中 3'));
      await tester.pumpAndSettle();
      // 三条未完成任务都在。
      expect(find.text('作品 p1'), findsOneWidget);
      expect(find.text('作品 p2'), findsOneWidget);
      expect(find.text('作品 p3'), findsOneWidget);
      // 已完成的那些不该出现在这个页签里。
      expect(find.text('作品 a1'), findsNothing);
    });

    testWidgets('进行中列表：暂停中的任务给出「开始缓存」主操作，其余给打开入口', (tester) async {
      await _pump(tester);
      final l10n = AppLocalizations.of(tester.element(find.byType(CachePage)))!;
      await tester.tap(find.text('下载中 3'));
      await tester.pumpAndSettle();
      // 暂停那条封面中央有「开始缓存」主操作。
      expect(find.byTooltip(l10n.startCache), findsOneWidget);
      // 网格卡把单条操作收进 ⋮ 菜单：三条任务各有一个菜单入口。
      expect(find.byTooltip(l10n.moreActions), findsNWidgets(3));
    });

    testWidgets('点封面中央的「开始缓存」会把暂停的任务放回队列', (tester) async {
      await _pump(tester);
      final l10n = AppLocalizations.of(tester.element(find.byType(CachePage)))!;
      await tester.tap(find.text('下载中 3'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(l10n.startCache));
      await tester.pumpAndSettle();
      // 假控制器不落盘，只要求这条路径不抛异常、UI 不塌。
      expect(tester.takeException(), isNull);
    });
  });

  group('缓存页工具栏', () {
    testWidgets('显示容量概览与排序、分组管理入口', (tester) async {
      await _pump(tester);
      await _showCached(tester);
      final l10n = AppLocalizations.of(tester.element(find.byType(CachePage)))!;
      // 概览按全部已完成内容汇总。
      expect(
        find.textContaining(l10n.cacheSummary(4, '').split(' · ').first),
        findsOneWidget,
      );
      expect(find.byTooltip(l10n.taskSort), findsOneWidget);
      expect(find.byTooltip(l10n.groupSettings), findsOneWidget);
    });

    testWidgets('排序菜单里能选最近更新', (tester) async {
      await _pump(tester);
      await _showCached(tester);
      final l10n = AppLocalizations.of(tester.element(find.byType(CachePage)))!;
      await tester.tap(find.byTooltip(l10n.taskSort));
      await tester.pumpAndSettle();
      expect(find.text(l10n.sortByRecent), findsOneWidget);
      await tester.tap(find.text(l10n.sortByRecent));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('缓存页窄窗口', () {
    testWidgets('窄窗口下不溢出，仍然铺出网格', (tester) async {
      await _pump(tester, size: const Size(500, 800));
      await _showCached(tester);
      expect(tester.takeException(), isNull);
      final l10n = AppLocalizations.of(tester.element(find.byType(CachePage)))!;
      // 新版分组卡把「N 个内容」和体积拼在一行：2 个内容 · 300 MB。
      expect(find.textContaining(l10n.folderContents(2)), findsOneWidget);
    });

    testWidgets('极窄窗口也不报 overflow', (tester) async {
      await _pump(tester, size: const Size(420, 700));
      expect(tester.takeException(), isNull);
    });
  });

  group('进入文件夹', () {
    testWidgets('点文件夹卡进到分组页，能看到分集列表', (tester) async {
      await _pump(tester);
      await _showCached(tester);
      await tester.tap(find.text(_seriesA));
      await tester.pumpAndSettle();
      // 进到了文件夹页：标题是分组名，列表里是这一组的分集。
      expect(find.byType(CacheFolderPage), findsOneWidget);
      expect(find.text('作品 a1'), findsOneWidget);
      expect(find.text('作品 a2'), findsOneWidget);
      // 其它组的内容不该跟进来。
      expect(find.text('作品 b1'), findsNothing);
    });

    testWidgets('文件夹里只有一条时也进这一层，不直接开播', (tester) async {
      await _pump(tester);
      await _showCached(tester);
      // 系列 B 只有一集 —— 卡片画的是文件夹，点下去就该进文件夹，
      // 而不是绕过这一层直接播放（那与卡片给人的预期不符）。
      await tester.tap(find.text(_seriesB));
      await tester.pumpAndSettle();
      expect(find.byType(CacheFolderPage), findsOneWidget);
      expect(find.text('作品 b1'), findsOneWidget);
    });
  });

  group('未归组的单条影片', () {
    // 真实反馈：「已缓存视频」里右边那两张（没归组的单条）点上去毫无反应，
    // 只有左侧那张文件夹卡能点开。根因是卡片只接了 onLongPress、没有 onTap，
    // 而且调用点把点击传成了「切换多选」。
    testWidgets('点一下就走播放这条路径，而不是死键', (tester) async {
      await _pump(tester);
      await _showCached(tester);
      final l10n = AppLocalizations.of(tester.element(find.byType(CachePage)))!;
      await tester.tap(find.text('作品 d1'));
      await tester.pumpAndSettle();
      // 用例里的任务没有真实文件，所以能观察到的反馈是「本地文件不存在」提示 ——
      // 这恰好证明确实调到了播放逻辑（修复前点下去什么都不会发生）。
      expect(find.text(l10n.localVideoMissing), findsOneWidget);
      expect(find.byType(CacheFolderPage), findsNothing);
    });
  });
}
