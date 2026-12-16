import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as path;

/// 归档目录只读一次。索引不保留打开的文件，阅读期间仍能删除或更新缓存。
class ComicArchive {
  ComicArchive._(this.pages);

  final List<ComicArchivePage> pages;
  List<String> get names => [for (final page in pages) page._header.filename];

  static Future<ComicArchive> open(String archivePath) => Isolate.run(() {
    final stat = File(archivePath).statSync();
    if (stat.size <= 22) throw StateError('归档不存在或为空：$archivePath');
    final input = InputFileStream(archivePath);
    try {
      final entries = <int, ComicArchivePage>{};
      for (final header in ZipDirectory().headers(input, files: false)) {
        if (header.uncompressedSize <= 0 || header.compressedSize <= 0) continue;
        final index = int.tryParse(path.basenameWithoutExtension(header.filename));
        if (index == null) continue;
        entries[index] = ComicArchivePage._(archivePath, stat.size, stat.modified, header);
      }
      if (entries.isEmpty) throw StateError('归档没有可读页面：$archivePath');
      final order = entries.keys.toList()..sort();
      return ComicArchive._([for (final index in order) entries[index]!]);
    } finally {
      input.closeSync();
    }
  });
}

class ComicArchivePage {
  ComicArchivePage._(this._path, this._size, this._modified, this._header);

  final String _path;
  final int _size;
  final DateTime _modified;
  final ZipFileHeader _header;

  // 一次最多解两页，避免把双页模式和前后预读的几十页同时送进 isolate。
  static final _waiting = Queue<Completer<void>>();
  static int _running = 0;

  Future<Uint8List> read() async {
    if (_running < 2) {
      _running++;
    } else {
      final ready = Completer<void>();
      _waiting.addLast(ready);
      await ready.future;
    }
    try {
      return await Isolate.run(_read);
    } finally {
      if (_waiting.isEmpty) {
        _running--;
      } else {
        _waiting.removeFirst().complete();
      }
    }
  }

  Uint8List _read() {
    final input = InputFileStream(_path);
    try {
      final stat = File(_path).statSync();
      if (stat.size != _size || stat.modified != _modified) {
        throw StateError('归档已更新，请重新打开：$_path');
      }
      input.setPosition(_header.localHeaderOffset);
      final file = ZipFile(_header)..read(input, verify: true);
      final bytes = file.getStream().toUint8List();
      if (bytes.length != _header.uncompressedSize || getCrc32(bytes) != _header.crc32) {
        throw StateError('归档页面不完整：${_header.filename}');
      }
      return bytes;
    } finally {
      input.closeSync();
    }
  }
}
