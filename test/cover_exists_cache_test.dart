// 回归：封面存在性判断的记忆化。
//
// `localCoverImage` / `folderCoverImage` 在 `build` / `itemBuilder` 里被调用
// （`cache_cards.dart` 四处、`cache_page.dart` 三处、`cache_folder_page.dart` 一处），
// 而 `File.existsSync()` 是同步系统调用 —— 列表滚动时每个卡片每次重建都做一次 stat；
// `folderCoverImage` 更是对组内**每个任务**逐个 stat，一个文件夹几十集就是几十次
// 同步 IO 串行跑在 build 里。
import 'dart:io';

import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/domain/models/download.dart';
import 'package:han1me_win_plus/src/features/cache/cache_cards.dart';

DownloadTask task({String? coverPath, String? coverUrl}) => DownloadTask(
  id: 'id',
  videoCode: 'code',
  title: 't',
  groupIds: const {},
  quality: '720p',
  status: DownloadStatus.completed,
  progress: 1,
  downloadedBytes: 0,
  totalBytes: 0,
  createdAt: 0,
  updatedAt: 0,
  localCoverPath: coverPath,
  coverUrl: coverUrl,
);

void main() {
  // appCachedImage 要读 platform channel，纯 test() 里必须先起 binding。
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory sandbox;

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('cover-exists-');
  });

  tearDown(() {
    if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
  });

  test('本地封面存在时用 FileImage', () {
    final path = '${sandbox.path}/cover.jpg';
    File(path).writeAsStringSync('x');
    final cover = localCoverImage(task(coverPath: path));
    expect(cover, isNotNull);
    expect(cover!.image, isA<FileImage>());
  });

  test('本地封面不存在且无网络封面时返回 null', () {
    // 不给 coverUrl：`appCachedImage` 要 path_provider 的平台实现，纯 test() 里没有，
    // 而「不存在的本地封面不能当 FileImage 用」这条不需要走网络分支就能验证。
    expect(localCoverImage(task(coverPath: '${sandbox.path}/missing.jpg')), isNull);
  });

  test('文件夹封面：第一条有本地图的优先', () {
    final first = '${sandbox.path}/a.jpg';
    final second = '${sandbox.path}/b.jpg';
    File(second).writeAsStringSync('x');
    final cover = folderCoverImage([
      task(coverPath: first, coverUrl: 'https://x/1.jpg'),
      task(coverPath: second, coverUrl: 'https://x/2.jpg'),
    ]);
    expect(cover, isNotNull);
    expect(cover!.image, isA<FileImage>(), reason: '该用第二条的本地封面');
  });

  test('文件夹封面：全部没有本地图且无网络封面时返回 null', () {
    expect(folderCoverImage([task(coverPath: '${sandbox.path}/none.jpg')]), isNull);
  });

  test('空任务列表不崩', () {
    expect(folderCoverImage(const []), isNull);
  });

  test('既无本地也无网络封面时返回 null', () {
    expect(localCoverImage(task()), isNull);
    expect(folderCoverImage([task()]), isNull);
  });

  test('记忆化：同一路径重复判断不再 stat（文件被删后 TTL 内仍说存在）', () {
    // 每个测试用独立路径，避免 _fileExistsCache 跨用例污染。
    final path = '${sandbox.path}/cached-${DateTime.now().microsecondsSinceEpoch}.jpg';
    final file = File(path)..writeAsStringSync('x');
    expect(localCoverImage(task(coverPath: path)), isNotNull);
    // 删掉文件：TTL 内仍命中缓存（这是有意的权衡，30 秒后自愈）。
    file.deleteSync();
    expect(
      localCoverImage(task(coverPath: path))?.image,
      isA<FileImage>(),
      reason: 'TTL 内命中缓存 —— 权衡：省掉滚动时的 stat，代价是 30 秒内的陈旧',
    );
  });
}
