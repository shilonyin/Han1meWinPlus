// 属性测试 + 反例搜索：`AppLogger.redact` 的脱敏不变量。
//
// ## 为什么写这个
//
// `redact` 是**安全关键**函数：它负责在日志落盘前抹掉凭据，泄漏一条就是
// 把 cookie / token 写进用户的 `%APPDATA%\...logs\app.log`。
// 但它完全由三条正则构成，正则最擅长「看起来对、边界上错」：
//   · 键名变体（`Cookie` / `cookie` / `COOKIE` / `set-cookie` / `X-Auth-Token`）
//   · 分隔符变体（`:` / `=` / `: ` / ` = `）
//   · 值里含分隔符（token 里带 `=` / base64 尾部的 `==`）
//   · 大小写混合、多个键相邻、值含引号
//
// 历史上这里已经修过两次（cookie 整段、查询串签名），说明边界确实容易漏。
//
// ## 做法
//
// 不用随机模糊：直接**穷举**一个「键名 × 分隔符 × 值形态」的笛卡尔积，
// 断言「敏感值不出现在输出里」。一旦某组失败就是真泄漏。
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/app_logger.dart';

void main() {
  // 键名：日志里真实会出现的形态。
  const keys = [
    'cookie',
    'Cookie',
    'COOKIE',
    'set-cookie',
    'Set-Cookie',
    'authorization',
    'Authorization',
    'token',
    'Token',
    'password',
    'passwd',
    'pwd',
    'secret',
    'api-key',
    'api_key',
    'apikey',
    'session',
    'csrf',
    'X-Auth-Token',
  ];

  // 分隔符：真实日志里出现过的写法。
  const separators = [':', '=', ': ', ' = ', ' : '];

  // 值形态：base64 / hex / 含等号 / 含分号 / 带引号。
  const values = [
    'abc123',
    'aGVsbG8gd29ybGQ=',
    'eyJhbGciOiJIUzI1NiJ9.payload.sig==',
    '5b2ad2a3f8ff763fdc0d951a6aa7175e200a7e5846873c887e078f40c8ec86f3',
    'v1; v2',
  ];

  group('键值对形态：敏感值必须被抹掉', () {
    for (final key in keys) {
      for (final sep in separators) {
        for (final value in values) {
          test('`$key$sep$value`', () {
            final out = AppLogger.redact('some prefix $key$sep$value suffix');
            // 值本身不能出现在输出里。
            expect(
              out.contains(value),
              isFalse,
              reason: '值泄漏了：输入 `$key$sep$value` → 输出 `$out`',
            );
          });
        }
      }
    }
  });

  group('查询串形态：签名参数必须被抹掉', () {
    const params = [
      'secure',
      'token',
      'sign',
      'signature',
      'expires',
      'authkey',
    ];
    const signatureValues = [
      'abc123',
      'aGVsbG8=',
      '5b2ad2a3f8ff763fdc0d951a6aa7175e200a7e5846873c887e078f40c8ec86f3',
      'sig,1735689600',
    ];
    for (final param in params) {
      for (final value in signatureValues) {
        test('`?$param=$value`', () {
          final out = AppLogger.redact(
            'https://vdownload.hembed.com/1-1080p.mp4?$param=$value',
          );
          expect(
            out.contains(value),
            isFalse,
            reason: '签名泄漏了：`?$param=$value` → 输出 `$out`',
          );
        });
      }
    }
  });

  group('引号包裹的值：整段必须被抹掉（实测泄漏过）', () {
    // 旧正则的值部分是 `[^\s;,"]+`：遇到引号直接匹配不到，于是
    // `password = "my secret pass"` 整段不脱敏；单引号更糟——只盖住第一个词，
    // 变成 `password = [已脱敏] secret pass'`，把后半段留在日志里。
    const quoted = [
      ('password = "my secret pass"', 'my secret pass'),
      ("password = 'my secret pass'", 'my secret pass'),
      ('token = "abc123"', 'abc123'),
      ('api_key = "sk-live-123"', 'sk-live-123'),
      ('password= "abc"', 'abc'),
      ('password ="abc"', 'abc'),
      ('secret: "a b c"', 'a b c'),
      ('password = ""', '""'),
    ];
    for (final (input, secret) in quoted) {
      test('`$input`', () {
        final out = AppLogger.redact(input);
        expect(
          out.contains(secret),
          isFalse,
          reason: '引号包裹的值泄漏了：`$input` → `$out`',
        );
      });
    }

    test('带空格的无引号值至少盖住第一段', () {
      final out = AppLogger.redact('password=my secret pass');
      expect(out.contains('my'), isFalse, reason: '第一个词没盖住：$out');
    });
  });

  group('整段 Cookie 头：所有对都要抹掉', () {
    test('`k=v; k2=v2` 形式不会漏掉第二对', () {
      const secret1 = 'SECRET_ONE_111';
      const secret2 = 'SECRET_TWO_222';
      final out = AppLogger.redact('Cookie: a=$secret1; b=$secret2');
      expect(out.contains(secret1), isFalse, reason: '第一对泄漏：$out');
      expect(out.contains(secret2), isFalse, reason: '第二对泄漏：$out');
    });
  });

  group('非敏感内容必须原样保留', () {
    // 脱敏不能把正常日志也吃掉，否则诊断信息就没了。
    const safe = [
      'dart=605ms [video] https://hanime1.me/watch?v=409655',
      '帧统计 99帧 | p50=2ms p95=43ms',
      '=== 应用启动 v2.0.1+1 pid=27960 ===',
      'https://hanime1.me/search?page=2&genre=2.5D&sort=最新上傳',
      '人机验证状态: ready=false solved=false open=false',
    ];
    for (final line in safe) {
      test('`${line.substring(0, 20)}…`', () {
        // 允许脱敏改写，但不允许把正常内容整段吃掉。
        final out = AppLogger.redact(line);
        expect(out, isNotEmpty);
        expect(out.length, greaterThan(line.length ~/ 2), reason: '内容被吃掉了：$out');
      });
    }
  });

  group('幂等性：对已脱敏的输出再脱敏不应破坏它', () {
    test('redact(redact(x)) == redact(x)', () {
      const inputs = [
        'Cookie: a=secret1; b=secret2',
        'authorization: Bearer abc123',
        'https://x.com/1.mp4?secure=sig123',
        'token=abc password=def',
      ];
      for (final input in inputs) {
        final once = AppLogger.redact(input);
        final twice = AppLogger.redact(once);
        expect(twice, once, reason: '二次脱敏改写了结果：`$input` → `$once` → `$twice`');
      }
    });
  });

  group('不崩：任意输入都不抛异常', () {
    final weird = [
      '',
      ' ',
      ':',
      '=',
      'cookie:',
      'cookie=',
      '?secure=',
      'Cookie: ;;;',
      '(((((',
      r'\n\t\r',
      'cookie' * 500,
    ];
    for (final input in weird) {
      test('`${input.length > 20 ? '${input.substring(0, 20)}…' : input}`', () {
        expect(() => AppLogger.redact(input), returnsNormally);
      });
    }
  });
}
