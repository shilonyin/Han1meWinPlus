import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/local/comic_store.dart';

/// 这本书是否在书库里（收藏）。
///
/// 卡片右下角的心形按钮要它。
///
/// 直接 `ref.watch(comicLibraryProvider)` 会让**每张卡**都订阅整个书库、再对收藏列表做一次线性扫描：
/// 30 张卡就是 30 个订阅 + 30 次扫描，书库里任何一本书变了 30 张卡全部重建。
///
/// 这里用 `select` 只挑出「这一本在不在」这一个布尔值。
/// 别本书的收藏变化对这张卡没有影响，Riverpod 比较到值没变就不会通知。
final isComicSavedProvider = Provider.autoDispose.family<bool, String>(
  (ref, comicId) => ref.watch(
    comicLibraryProvider.select(
      (library) =>
          library.valueOrNull?.favorites.any((item) => item.id == comicId) ??
          false,
    ),
  ),
);
