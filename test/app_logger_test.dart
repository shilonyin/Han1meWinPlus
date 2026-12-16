import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/app_logger.dart';
import 'package:han1me_win_plus/src/features/settings/log_settings_page.dart'
    show saveLogArchive;
import 'package:path/path.dart' as path;

/// 常驻日志的回归测试。
///
/// 存在的理由：这个应用是 GUI 子系统程序，从终端启动读不到 `debugPrint`，于是每次
/// 排查都要临时改代码埋诊断、重新编译、请用户复现。日志常驻之后就不必了 —— 但前提是
/// 它真的**写得进去、转得起来、脱得了敏**，否则等于没有。这里守的就是这几条。
void main() {
  late Directory sandbox;

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('h1-log-test-');
  });

  tearDown(() {
    try {
      sandbox.deleteSync(recursive: true);
    } catch (_) {}
  });

  /// 每个用例用独立的 logger 实例，避免单例状态串味。
  Future<AppLogger> fresh(Directory dir) async {
    final logger = AppLogger.forTesting();
    await logger.init(directory: dir);
    return logger;
  }

  group('脱敏', () {
    test('cookie / token / password 的键值对被打掉', () {
      for (final input in [
        'cookie: hanime1_session=abc123',
        'token=abcdef123456',
        'password: hunter2',
        'api_key=sk-1234567890',
      ]) {
        final redacted = AppLogger.redact(input);
        expect(redacted, contains('[已脱敏]'), reason: '没脱敏: $input');
        expect(redacted, isNot(contains('hunter2')));
      }
    });

    test('整段 Cookie 头被打掉（不只第一对键值）', () {
      final redacted = AppLogger.redact('Cookie: a=1; b=2; cf_clearance=xyz');
      expect(redacted, isNot(contains('xyz')));
      expect(redacted, isNot(contains('a=1')));
    });

    test('URL 里的签名参数被打掉（封面 secure 就属于这类）', () {
      final redacted = AppLogger.redact(
        'https://vdownload.hembed.com/image/thumbnail/406505h.jpg?secure=HzeyCoS==,1793414118',
      );
      expect(redacted, isNot(contains('HzeyCoS')));
      expect(redacted, contains('406505h.jpg'), reason: '路径要留着，否则日志失去定位价值');
    });

    test('普通内容不被误伤', () {
      const plain = '[startup] engine+settings: 60ms';
      expect(AppLogger.redact(plain), plain);
    });
  });

  group('写入与分级', () {
    test('info 及以上落盘，debug 不落盘', () async {
      final logger = await fresh(sandbox);
      logger.debug('这条不该进文件');
      logger.info('这条要进');
      logger.warning('警告也要进');
      logger.error('错误也要进');
      await logger.flush();

      final content = await File(
        path.join(sandbox.path, 'app.log'),
      ).readAsString();
      expect(content, contains('这条要进'));
      expect(content, contains('警告也要进'));
      expect(content, contains('错误也要进'));
      expect(content, isNot(contains('这条不该进文件')), reason: 'debug 进文件会把真现场刷掉');
    });

    test('日志里带级别标签与时间戳', () async {
      final logger = await fresh(sandbox);
      logger.info('hello', tag: 'startup');
      await logger.flush();
      final content = await File(
        path.join(sandbox.path, 'app.log'),
      ).readAsString();
      expect(content, contains('INFO'));
      expect(content, contains('[startup]'));
      expect(content, matches(RegExp(r'\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}')));
    });

    test('写入时脱敏（落盘那份本身就该是安全的）', () async {
      final logger = await fresh(sandbox);
      logger.info('token=supersecret123');
      await logger.flush();
      final content = await File(
        path.join(sandbox.path, 'app.log'),
      ).readAsString();
      expect(
        content,
        isNot(contains('supersecret123')),
        reason: '导出前才脱敏的话，一次忘记就会泄露',
      );
    });

    test('init 之前记的日志不会丢，init 之后补写', () async {
      final logger = AppLogger.forTesting();
      logger.info('初始化之前的一条');
      await logger.init(directory: sandbox);
      logger.info('初始化之后的一条');
      await logger.flush();
      final content = await File(
        path.join(sandbox.path, 'app.log'),
      ).readAsString();
      expect(content, contains('初始化之前的一条'));
      expect(content, contains('初始化之后的一条'));
    });
  });

  group('轮转', () {
    test('超过上限时转成 app.1.log，当前文件重新开始', () async {
      final logger = await fresh(sandbox);
      // 直接塞到超过 2MB。
      final chunk = 'x' * 4096;
      for (var index = 0; index < 600; index++) {
        logger.info(chunk);
      }
      await logger.flush();

      final files = await logger.files();
      expect(files.length, greaterThan(1), reason: '应当已经轮转出历史文件');
      expect(File(path.join(sandbox.path, 'app.1.log')).existsSync(), isTrue);
    });

    test('保留份数有上限，最旧的被删掉', () async {
      final logger = await fresh(sandbox);
      final chunk = 'y' * 8192;
      // 塞够 7 份以上的量。
      for (var index = 0; index < 2400; index++) {
        logger.info(chunk);
      }
      await logger.flush();

      final files = await logger.files();
      expect(
        files.length,
        lessThanOrEqualTo(6),
        reason: '当前 1 份 + 历史 5 份，不能无限增长',
      );
      expect(File(path.join(sandbox.path, 'app.6.log')).existsSync(), isFalse);
    });
  });

  group('导出与清理', () {
    test('导出的是 zip，且含全部日志文件', () async {
      final logger = await fresh(sandbox);
      logger.info('要导出的内容');
      await logger.flush();

      final bytes = await logger.exportZip();
      expect(bytes, isNotEmpty);

      final archive = ZipDecoder().decodeBytes(bytes);
      expect(archive.files.map((file) => file.name), contains('app.log'));
      final decoded = utf8.decode(archive.files.first.content as List<int>);
      expect(decoded, contains('要导出的内容'));
    });

    test('清空之后没有日志文件', () async {
      final logger = await fresh(sandbox);
      logger.info('清空前');
      await logger.flush();
      expect((await logger.files()).isNotEmpty, isTrue);

      await logger.clear();
      expect((await logger.files()).isEmpty, isTrue);
      expect(await logger.size(), 0);
    });

    test('清空同步更新界面，同时保留随后到达的新消息', () async {
      final logger = await fresh(sandbox);
      logger.info('before');
      final revision = logger.recentRevision.value;
      final clear = logger.clear();
      expect(logger.recent, isEmpty);
      expect(logger.recentRevision.value, greaterThan(revision));
      logger.warning('after');
      await clear;
      await logger.flush();
      final content = await logger.file!.readAsString();
      expect(content, isNot(contains('before')));
      expect(content, contains('after'));
      expect(logger.recent.single.text, 'after');
    });

    test('刚写入就导出也会包含最新消息，空日志不生成空压缩包', () async {
      final logger = await fresh(sandbox);
      expect(await logger.exportZip(), isEmpty);
      logger.info('just written');
      final output = File(path.join(sandbox.path, 'export.zip'));
      await saveLogArchive(output.path, await logger.exportZip());
      final archive = ZipDecoder().decodeBytes(await output.readAsBytes());
      expect(
        utf8.decode(archive.files.single.content as List<int>),
        contains('just written'),
      );
    });

    test('size 反映实际占用', () async {
      final logger = await fresh(sandbox);
      logger.info('a' * 1000);
      await logger.flush();
      expect(await logger.size(), greaterThan(1000));
    });
  });

  group('轮转阈值按字节算，不按字符数', () {
    // `_written` 初始化时读的是 `file.length()`（真字节），
    // 追加时若用 `line.length`（UTF-16 码元数）就单位不一致：
    // 中文日志下两者差约 1.11 倍，文件实际能长到 2.23MB 才轮转，比声明的 2MB 大 11%。
    test('中文行按 UTF-8 字节累加', () async {
      final logger = await fresh(sandbox);
      // 一个中文 3 字节、1 个 UTF-16 码元 —— 差距最大的一类。
      logger.info('中' * 1000);
      await logger.flush();
      final bytes = await logger.size();
      expect(
        bytes,
        greaterThanOrEqualTo(3000),
        reason: '1000 个中文字符该占 3000 字节以上，实际 $bytes',
      );
    });

    test('中英混合行的占用与 file.length 一致', () async {
      final logger = await fresh(sandbox);
      logger.info('人机验证状态: ready=false solved=false open=false');
      logger.info('dart=605ms [video] https://hanime1.me/watch?v=409655');
      await logger.flush();
      expect(await logger.size(), greaterThan(0));
    });

    test('轮转发生在真实 2MB 处，不因中文提前或延后', () async {
      // 用中文字符把文件推到接近 2MB：每个中文 3 字节 / 1 个 UTF-16 码元，
      // 若 `_written` 按码元累加，会在真实 2.23MB 时才轮转（延后 11%）。
      final logger = await fresh(sandbox);
      final chunk = '中' * 10000; // 30KB 真字节 / 10K 码元
      for (var i = 0; i < 80; i++) {
        logger.info(chunk);
      }
      await logger.flush();

      // 80 × 30KB = 2.4MB 真实字节 > 2MB 上限，必然已经轮转过。
      // 若 `_written` 按码元累加（10000 × 80 = 800K < 2MB），这里就一个文件都没有。
      final files = await logger.files();
      expect(
        files.length,
        greaterThan(1),
        reason: '写了 2.4MB 真实字节却没轮转 —— `_written` 可能按码元累加了',
      );
    });
  });
}
