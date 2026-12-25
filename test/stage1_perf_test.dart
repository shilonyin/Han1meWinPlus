import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/debounced_cache_info_repository.dart';
import 'package:han1me_win_plus/src/data/remote/windows_registry.dart';
import 'package:path/path.dart' as path;

void main() {
  group('DebouncedJsonCacheInfoRepository', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('han1me_cache_repo_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('O(1) 写入查询与防抖批量落盘及重载恢复', () async {
      final indexPath = path.join(tempDir.path, 'han1me_images.json');
      final repo = DebouncedJsonCacheInfoRepository(
        path: indexPath,
        flushDelay: const Duration(milliseconds: 80),
      );
      await repo.open();

      for (var i = 0; i < 20; i++) {
        await repo.insert(
          CacheObject(
            'https://example.com/img_$i.jpg',
            key: 'key_$i',
            relativePath: 'img_$i.jpg',
            validTill: DateTime.now().add(const Duration(days: 7)),
          ),
        );
      }

      // 写入立即在内存可见，但防抖窗口内不抢着写盘。
      final hit = await repo.get('key_12');
      expect(hit, isNotNull);
      expect(hit!.relativePath, 'img_12.jpg');

      await repo.flush();
      expect(await File(indexPath).exists(), isTrue);
      await repo.close();

      // 重新打开后所有 20 条记录完整恢复。
      final reopened = DebouncedJsonCacheInfoRepository(path: indexPath);
      await reopened.open();
      final all = await reopened.getAllObjects();
      expect(all.length, 20);
      expect((await reopened.get('key_19'))?.relativePath, 'img_19.jpg');
      await reopened.close();
    });
  });

  group('WindowsRegistry FFI', () {
    test('Windows 平台下可直接经 FFI 读取系统注册表且不抛异常', () {
      if (!Platform.isWindows) return;
      final productName = WindowsRegistry.readString(
        WindowsRegistry.hkeyLocalMachine,
        r'SOFTWARE\Microsoft\Windows NT\CurrentVersion',
        'ProductName',
      );
      expect(productName, isNotNull);
      expect(productName, isNotEmpty);
      final missing = WindowsRegistry.readDword(
        WindowsRegistry.hkeyCurrentUser,
        r'Software\Han1meWinPlus_NonExistent_Test_Key',
        'MissingValue',
      );
      expect(missing, isNull);
    });
  });
}
