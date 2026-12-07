import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/keep_alive_for.dart';

import '../../data/getchu_repository.dart';
import '../../domain/models/getchu_preview.dart';

final getchuPreviewsProvider = FutureProvider.autoDispose.family<GetchuPreviewFeed, String>((ref, month) {
  // Getchu 预告：同上。
  keepAliveFor(ref, const Duration(minutes: 10));
  return ref.watch(getchuRepositoryProvider).previews(month);
});

final getchuPreviewDetailProvider = FutureProvider.autoDispose.family<GetchuPreviewDetail, String>((ref, id) {
  // Getchu 预告：同上。
  keepAliveFor(ref, const Duration(minutes: 10));
  return ref.watch(getchuRepositoryProvider).detail(id);
});
