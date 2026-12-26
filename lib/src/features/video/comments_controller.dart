
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/keep_alive_for.dart';
import '../../data/han1me_repository.dart';
import '../../domain/models/video.dart';
import '../settings/settings_controller.dart';
import '../account/account_controller.dart';
final commentsProvider = FutureProvider.autoDispose.family<CommentPage, String>((ref, id) async {
  keepAliveFor(ref, const Duration(minutes: 10));
  ref.watch(accountProvider.select((value) => value.valueOrNull?.cookie ?? ''));
  return ref.read(han1meRepositoryProvider).comments((await ref.watch(settingsProvider.future)).resolvedBaseUrl, id);
});
