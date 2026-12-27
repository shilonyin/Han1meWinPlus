import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/keep_alive_for.dart';

import '../../core/app_logger.dart';
import '../../data/han1me_repository.dart';
import '../../domain/models/library.dart';
import '../account/account_controller.dart';
import '../settings/settings_controller.dart';
import '../../data/local/library_repository.dart';

/// 最近一次已拉取的远端库内存快照（按账号 ID 隔离）。
///
/// 供详情页与作者页在首帧直接读取收藏/订阅状态，而不会因为 watch
/// [remoteLibraryProvider] 在刚点进视频时冷触发 5–9 页并发网络风暴抢占播放带宽。
final cachedRemoteLibraryProvider =
    StateProvider<({String userId, RemoteLibrary library})?>((ref) {
      // 账号登出或切换时立即失效内存快照，避免跨账号残留旧收藏/订阅状态。
      ref.listen<String?>(
        accountProvider.select((async) => async.valueOrNull?.id),
        (prev, next) {
          if (prev != next) ref.invalidateSelf();
        },
      );
      return null;
    });

/// 读取当前登录账号已缓存的远端库快照（不会主动发网络请求）。
RemoteLibrary? watchCachedRemoteLibrary(WidgetRef ref, String? userId) {
  if (userId == null || userId.isEmpty) return null;
  final snapshot = ref.watch(cachedRemoteLibraryProvider);
  return snapshot?.userId == userId ? snapshot!.library : null;
}

final remoteLibraryProvider = FutureProvider.autoDispose<RemoteLibrary>((ref) async {
  keepAliveFor(ref, const Duration(minutes: 5));
  final account = await ref.watch(accountProvider.future);
  if (account?.id == null) throw StateError('Not logged in');
  final settings = await ref.watch(settingsProvider.future);
  // 失败时记一条带上下文的日志再抛。
  //
  // 这里**不吞掉异常**：界面靠 error 态决定显示什么，静默退回旧数据会让「我的」页
  // 看起来是最新的、实际是陈的。日志的价值在于把原因留档 —— 实测正是靠它才看清
  // 那次是 `HttpException: 信号灯超时时间已到`（站点把 .com 301 到 .me，每个请求
  // 多一跳，叠加代理后首字节在 500ms 量级，四个并发请求里偶发一个超时）。
  // 分区级的容错在 `Han1meApi.library` 里做：单个分区取不到就留空，不再整页失败。
  try {
    final library = await ref.watch(han1meRepositoryProvider).library(settings.resolvedBaseUrl, account!.id!);
    ref.read(cachedRemoteLibraryProvider.notifier).state = (
      userId: account.id!,
      library: library,
    );
    await ref.read(libraryProvider.notifier).cacheRemote(library);
    return library;
  } catch (error, stack) {
    AppLogger.instance.error('拉取「我的」失败', tag: 'library', error: error, stackTrace: stack);
    rethrow;
  }
});

/// 删掉站点上的一条观看历史。
///
/// 站点接口是 `DELETE /user/tab-item/<videoId>`，要 CSRF token；成功后让远端库重新拉一遍，
/// 免得界面还留着已经删掉的条目。失败时把异常抛给调用方，由界面决定怎么提示。
Future<void> deleteRemoteHistory(WidgetRef ref, String videoId) async {
  final repo = ref.read(han1meRepositoryProvider);
  final accountFuture = ref.read(accountProvider.future);
  final settingsFuture = ref.read(settingsProvider.future);
  final libraryToken = ref.read(remoteLibraryProvider).valueOrNull?.csrfToken;
  final account = await accountFuture;
  final token = libraryToken ?? account?.csrfToken;
  if (account?.id == null || token == null) {
    throw StateError('未登录，无法删除在线观看历史');
  }
  final settings = await settingsFuture;
  await repo.deleteHistory(settings.resolvedBaseUrl, token, videoId);
  if (ref.context.mounted) {
    ref.invalidate(remoteLibraryProvider);
  }
}
