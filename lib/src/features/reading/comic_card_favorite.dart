import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/local/comic_store.dart';

/// 收藏的漫画 id 集合。
///
/// 卡片只问「这一本在不在」，但直接从 `favorites` 列表 `any()` 是每张卡一次 O(n) 扫描：
/// 30 张卡乘 200 本收藏，一次滚动就是 6000 次比较。收成集合后单次查询是 O(1)，
/// 代价是书库每变一次重建一次集合，比每张卡各扫一遍便宜得多。
///
/// 集合每次都是新对象（`Set` 不重写 `==`）。
/// 所以订阅方必须再套一层 `.select((ids) => ids.contains(id))`，把比较落到布尔值上；
/// 否则集合重建会连带卡片重建。
final savedComicIdsProvider = Provider.autoDispose<Set<String>>((ref) {
  final library = ref.watch(
    comicLibraryProvider.select((state) => state.valueOrNull),
  );
  if (library == null) return const <String>{};
  return {for (final item in library.favorites) item.id};
});

/// 这本书是否在书库里（收藏）。
///
/// 卡片右下角的心形按钮要它。
///
/// 直接 `ref.watch(comicLibraryProvider)` 会让**每张卡**都订阅整个书库、再对收藏列表做一次线性扫描：
/// 30 张卡就是 30 个订阅 + 30 次扫描，书库里任何一本书变了 30 张卡全部重建。
///
/// 这里从 [savedComicIdsProvider] 的 id 集合里只挑出「这一本在不在」这一个布尔值。
/// 别本书的收藏变化对这张卡没有影响，Riverpod 比较到值没变就不会通知。
final isComicSavedProvider = Provider.autoDispose.family<bool, String>(
  (ref, comicId) =>
      ref.watch(savedComicIdsProvider.select((ids) => ids.contains(comicId))),
);
