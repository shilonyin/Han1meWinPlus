import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/local/comic_archive.dart';

void main() {
  late Directory root;
  late File file;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('comic_pages_');
    file = File('${root.path}/本地 漫画.zip');
  });
  tearDown(() => root.delete(recursive: true));

  test('读取目录只记录有效页，按数字排序，按需读取，不生成临时图片', () async {
    final zip = Archive()
      ..addFile(ArchiveFile.bytes('10.image', List.filled(512, 10)))
      ..addFile(ArchiveFile.bytes('2.image', [2, 3, 4]))
      ..addFile(ArchiveFile.bytes('3.image', []))
      ..addFile(ArchiveFile.bytes('metadata.txt', [8]));
    await file.writeAsBytes(ZipEncoder().encode(zip));
    final book = await ComicArchive.open(file.path);
    expect(book.names, ['2.image', '10.image']);
    final bytes = await Future.wait([book.pages.last.read(), book.pages.first.read()]);
    expect(bytes.first, List.filled(512, 10));
    expect(bytes.last, [2, 3, 4]);
    expect(root.listSync(), hasLength(1));
    await file.delete();
    await expectLater(book.pages.first.read(), throwsA(isA<FileSystemException>()));
  });

  test('归档被替换后不再用旧偏移读取，新索引能正常读取', () async {
    Future<void> replace(List<int> bytes) => file.writeAsBytes(
      ZipEncoder().encode(Archive()..addFile(ArchiveFile.bytes('1.image', bytes))),
    );
    await replace([1]);
    final old = await ComicArchive.open(file.path);
    await replace([3, 4, 5, 6]);
    await expectLater(old.pages.single.read(), throwsA(anything));
    final fresh = await ComicArchive.open(file.path);
    expect(await fresh.pages.single.read(), [3, 4, 5, 6]);
  });

  test('拒绝空壳归档', () async {
    await file.writeAsBytes(ZipEncoder().encode(Archive()));
    await expectLater(ComicArchive.open(file.path), throwsStateError);
  });
}
