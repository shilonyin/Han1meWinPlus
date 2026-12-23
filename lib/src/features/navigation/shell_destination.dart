import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// 主导航壳常驻分支索引。
abstract final class ShellBranchIndex {
  static const int home = 0;
  static const int library = 1;
  static const int cache = 2;
  static const int settings = 3;
  static const int reading = 4;
  static const int checkIn = 5;
  static const int previews = 6;
  static const int hentai = 7;
  static const int short = 8;
  static const int mine = 9;

  /// 完整主导航壳的常驻分支总数。
  static const int fullCount = 10;
}

/// 主导航壳内置三分类路由路径。
abstract final class ShellCategoryPath {
  static const String previews = '/category/previews';
  static const String hentai = '/category/hentai';
  static const String short = '/category/short';
}

/// 将 `/search?genre=...`（无其它搜索参数时）映射为壳内常驻分类路径。
///
/// 用于把顶部导航、外部深链或全屏页返回时的三大主分类统一收敛到壳内保活分支，
/// 既保留已加载数据与滚动位置，又避免卸载重绘顶部导航栏。
String? shellCategoryPathFor(Uri uri) {
  if (uri.path == ShellCategoryPath.previews) return ShellCategoryPath.previews;
  if (uri.path == ShellCategoryPath.hentai) return ShellCategoryPath.hentai;
  if (uri.path == ShellCategoryPath.short) return ShellCategoryPath.short;
  if (uri.path != '/search') return null;
  if (uri.queryParameters.length != 1) return null;
  final genre = uri.queryParameters['genre'];
  return switch (genre) {
    '新番預告' || '新番预告' => ShellCategoryPath.previews,
    '里番' || '裏番' => ShellCategoryPath.hentai,
    '泡面番' || '泡麵番' => ShellCategoryPath.short,
    _ => null,
  };
}

/// 打开侧栏 / 顶栏 / 抽屉里的一个目的地。
///
/// 分支根走 [StatefulNavigationShell.goBranch]（懒激活且访问后永久保活，切换零重载），
/// 分支内的子路由走 [GoRouter.go]。
///
/// 两条路都不能换成 `push`：`push` 会把这条路径写进「当前分支」的 matchList，
/// 却不切换 `currentIndex`。之后 `goBranch` 恢复的就是那个被污染的 matchList，
/// 于是点了「首页」显示的却是上次 push 进去的子页 —— 而且侧栏高亮还停在首页，
/// 看上去就像点了没反应。用 `go` 则会让 go_router 重建 matchList 并把
/// `currentIndex` 切到该路径所属的分支。
void openShellDestination(
  BuildContext context,
  StatefulNavigationShell navigationShell,
  String location,
) {
  final branchCount = navigationShell.route.branches.length;
  final hasCategoryBranches = branchCount > ShellBranchIndex.short;
  final uri = Uri.tryParse(location);
  final categoryPath = uri == null ? null : shellCategoryPathFor(uri);

  if (hasCategoryBranches && categoryPath != null) {
    final targetIndex = switch (categoryPath) {
      ShellCategoryPath.previews => ShellBranchIndex.previews,
      ShellCategoryPath.hentai => ShellBranchIndex.hentai,
      ShellCategoryPath.short => ShellBranchIndex.short,
      _ => null,
    };
    if (targetIndex != null) {
      if (navigationShell.currentIndex != targetIndex) {
        navigationShell.goBranch(targetIndex);
      }
      return;
    }
  }

  switch (location) {
    case '/':
      // 恒回分支根：侧栏的「首页」就该是首页，不是首页分支上次停留的子页。
      navigationShell.goBranch(ShellBranchIndex.home, initialLocation: true);
    case '/settings':
      if (branchCount > ShellBranchIndex.settings) {
        navigationShell.goBranch(
          ShellBranchIndex.settings,
          initialLocation: true,
        );
      } else {
        context.go(location);
      }
    case '/cache':
      if (branchCount > ShellBranchIndex.cache) {
        navigationShell.goBranch(ShellBranchIndex.cache, initialLocation: true);
      } else {
        context.go(location);
      }
    case '/library':
      if (branchCount > ShellBranchIndex.library) {
        navigationShell.goBranch(
          ShellBranchIndex.library,
          initialLocation: true,
        );
      } else {
        context.go(location);
      }
    case '/reading':
      if (branchCount > ShellBranchIndex.reading) {
        if (navigationShell.currentIndex != ShellBranchIndex.reading) {
          navigationShell.goBranch(ShellBranchIndex.reading);
        }
      } else {
        context.go(location);
      }
    case '/check-in':
      if (branchCount > ShellBranchIndex.checkIn) {
        if (navigationShell.currentIndex != ShellBranchIndex.checkIn) {
          navigationShell.goBranch(ShellBranchIndex.checkIn);
        }
      } else {
        context.go(location);
      }
    case '/mine':
      if (branchCount > ShellBranchIndex.mine) {
        if (navigationShell.currentIndex != ShellBranchIndex.mine) {
          navigationShell.goBranch(ShellBranchIndex.mine);
        }
      } else {
        context.go(location);
      }
    default:
      context.go(location);
  }
}
