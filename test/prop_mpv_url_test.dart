// 属性测试 + 反例搜索：`WindowsProxy.mpvUrl` 的转换不变量。
//
// 这个函数决定 mpv 用什么代理。注释写着两条性质：
//   · 「mpv 只支持 HTTP 代理……所以这里恒定输出 `http://`」
//   · 「带凭据的取值原样接受并保留（实测）」
//
// 而 `windows_proxy.dart` 的 `mpvUrl` 注释里还记着一条实测结论：
// 「传 `socks5://` 时两套网络栈都不会去连代理端口（静默按直连处理）」——
// 也就是说**输出格式错了不会报错，只会静默走直连**，用户看到的就是「视频一直转圈」。
// 这种情况没有异常可查，只能靠不变量钉住。
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/remote/windows_proxy.dart';

void main() {
  group('恒定输出 http://', () {
    const rules = [
      'PROXY 127.0.0.1:7890',
      'PROXY 127.0.0.1:7890; DIRECT',
      'proxy 127.0.0.1:7890',
      'Proxy 192.168.1.1:8080; PROXY 10.0.0.1:3128',
      'PROXY user:pass@127.0.0.1:7890',
      'DIRECT; PROXY 127.0.0.1:7890',
    ];
    for (final rule in rules) {
      test('`$rule`', () {
        final url = WindowsProxy.mpvUrl(rule);
        expect(url, isNotNull, reason: '该有代理却返回 null');
        expect(url, startsWith('http://'), reason: '输出了非 http 协议：$url');
        expect(url, isNot(contains('socks')), reason: '输出了 socks：$url');
      });
    }
  });

  group('没有可用代理时返回 null（不能伪造一个）', () {
    const rules = [
      'DIRECT',
      '',
      '   ',
      null,
      'PROXY',
      'PROXY ',
      'PROXY;',
      'PROXY ; DIRECT',
    ];
    for (final rule in rules) {
      test('`${rule ?? 'null'}`', () {
        expect(WindowsProxy.mpvUrl(rule), isNull, reason: '不该有代理却返回了值');
      });
    }
  });

  group('端口必须保留', () {
    test('各种端口', () {
      for (final port in [1, 80, 3128, 7890, 65535]) {
        final url = WindowsProxy.mpvUrl('PROXY 127.0.0.1:$port');
        expect(url, contains(':$port'), reason: '端口丢了：$url');
      }
    });

    test('默认端口 80 不被归一化掉（实测踩过）', () {
      // `Uri.hasPort` 对 `http://host:80` 返回 false（Dart 归一化掉了默认端口），
      // 于是旧实现把它判成「没有代理」，mpv 静默走直连 —— 视频一直转圈。
      final url = WindowsProxy.mpvUrl('PROXY 127.0.0.1:80');
      expect(url, isNotNull, reason: '80 端口被误判成无代理');
      expect(url, contains(':80'));
    });

    test('端口缺失、越界、为空时都拒绝', () {
      const bad = [
        'PROXY 127.0.0.1', // 没写端口
        'PROXY 127.0.0.1:', // 冒号后空着（Uri 会归一化成 80，不能当 80 用）
        'PROXY 127.0.0.1:0',
        'PROXY 127.0.0.1:65536',
        'PROXY 127.0.0.1:-1',
        'PROXY :7890',
      ];
      for (final rule in bad) {
        expect(WindowsProxy.mpvUrl(rule), isNull, reason: '残缺/越界端口被接受了：$rule');
      }
    });
  });

  group('凭据原样保留', () {
    test('user:pass@host:port', () {
      final url = WindowsProxy.mpvUrl('PROXY myuser:mypass@127.0.0.1:7890');
      expect(url, contains('myuser:mypass@'), reason: '凭据丢了：$url');
      expect(url, startsWith('http://'), reason: '协议错了：$url');
    });

    test('凭据里含 @ 与 :', () {
      // 用户名/密码里出现分隔符时，`_parse` 能不能正确切分？
      for (final cred in ['u:p', 'u@x:p', 'u:p@q', 'a:b:c']) {
        expect(
          () => WindowsProxy.mpvUrl('PROXY $cred@127.0.0.1:7890'),
          returnsNormally,
          reason: '凭据 `$cred` 导致崩溃',
        );
      }
    });
  });

  group('多个 PROXY 条目：取第一个', () {
    test('按出现顺序', () {
      final url = WindowsProxy.mpvUrl('PROXY 1.1.1.1:1; PROXY 2.2.2.2:2');
      expect(url, contains('1.1.1.1:1'), reason: '没取第一个：$url');
    });
  });

  group('不崩：畸形输入', () {
    final weird = [
      'PROXY :',
      'PROXY ::',
      'PROXY [::1]:7890',
      'PROXY localhost:7890',
      'PROXY 127.0.0.1',
      'PROXY 127.0.0.1:',
      'PROXY :7890',
      'PROXY 127.0.0.1:99999',
      'PROXY 127.0.0.1:-1',
      'PROXY 127.0.0.1:abc',
      'PROXY ${'a' * 500}:1',
      'PROXY 中文主机:7890',
      ';;;',
      '=',
    ];
    for (final rule in weird) {
      test('`${rule.length > 30 ? '${rule.substring(0, 30)}…' : rule}`', () {
        late final String? result;
        expect(() => result = WindowsProxy.mpvUrl(rule), returnsNormally);
        // 返回值要么是 null，要么是合法的 http:// URL —— 不能是空串或半截。
        if (result != null) {
          expect(result, startsWith('http://'), reason: '畸形输入产出了非法 URL：$result');
          expect(result, isNot(contains('null')), reason: 'URL 里出现了 null：$result');
        }
      });
    }
  });

  group('确定性', () {
    test('同一输入必返回同一值', () {
      const rules = ['PROXY 127.0.0.1:7890', 'DIRECT', 'PROXY a:b@1.2.3.4:5'];
      for (final rule in rules) {
        expect(WindowsProxy.mpvUrl(rule), WindowsProxy.mpvUrl(rule));
      }
    });
  });
}
