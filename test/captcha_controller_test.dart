// 回归测试：人机验证网页的加载、失败态与登录提交的状态迁移。
//
// 守住三件事：
//   · 加载不到（卡住、超时、被跳走）必须落到看得见的失败态，不能无限转圈；
//   · 失败态一旦确定，不会被后续的网页状态上报清回「加载中」；
//   · 登录提交后页面跳走 = 成功，不能被误判成「旧会话」。
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/remote/login_outcome.dart';
import 'package:han1me_win_plus/src/features/account/captcha_pane.dart';

void main() {
  group('加载与超时', () {
    test('页面迟迟不加载完：超时后进入失败态，并给出原因', () async {
      final controller = CaptchaController();
      addTearDown(controller.dispose);
      controller.startWatchdog(timeout: const Duration(milliseconds: 40));
      expect(controller.failed, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(controller.failed, isTrue, reason: '不能一直停在加载中');
      expect(controller.failureReason, contains('超时'));
    });

    test('按时加载完：不会误判成失败', () async {
      final controller = CaptchaController();
      addTearDown(controller.dispose);
      controller.startWatchdog(timeout: const Duration(milliseconds: 80));
      controller.markLoaded();
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(controller.failed, isFalse);
      expect(controller.loaded, isTrue);
      expect(controller.failureReason, isNull);
    });

    test('HTTP 错误 / 连不上：记下原因，加载成功后清掉', () async {
      final controller = CaptchaController();
      addTearDown(controller.dispose);
      controller.markFailed('登录页返回错误（404），请重试');
      expect(controller.failed, isTrue);
      expect(controller.failureReason, contains('404'));
      controller.markLoaded();
      expect(controller.failureReason, isNull);
      expect(controller.failed, isFalse);
    });
  });

  group('失败态不被覆盖', () {
    test('网页状态回传不会把加载失败态冲回加载中', () async {
      final controller = CaptchaController();
      addTearDown(controller.dispose);
      controller.markFailed('登录页返回错误（404）');
      controller.applyPageState(ready: false, solved: false, challengeOpen: false);
      expect(controller.failed, isTrue, reason: '失败态不能被普通状态上报清掉');
      expect(controller.failureReason, contains('404'));
    });
  });

  group('旧会话', () {
    test('没提交就被跳走：按旧会话失败处理', () async {
      final controller = CaptchaController();
      addTearDown(controller.dispose);
      controller.markLoaded();
      expect(controller.loginInFlight, isFalse);
      controller.markRedirected('/home');
      expect(controller.failed, isTrue);
      expect(controller.sessionStale, isTrue);
      expect(controller.failureReason, contains('/home'));
      expect(controller.loaded, isFalse, reason: '不能假装加载完成');
    });

    test('清除旧会话重试会复位失败态与旧会话标记，并换一块新网页', () async {
      final controller = CaptchaController();
      addTearDown(controller.dispose);
      controller.markRedirected('/home');
      await controller.retry(clearSession: true);
      expect(controller.failed, isFalse);
      expect(controller.sessionStale, isFalse);
      expect(controller.failureReason, isNull);
      expect(controller.attempt, 1, reason: '换 key 重建网页，旧的卡住那块丢掉');
    });

    test('普通重试同样复位失败态', () async {
      final controller = CaptchaController();
      addTearDown(controller.dispose);
      controller.markFailed('人机验证加载超时');
      final before = controller.attempt;
      await controller.retry();
      expect(controller.failed, isFalse);
      expect(controller.attempt, before + 1);
    });
  });

  group('登录提交的状态迁移', () {
    test('提交后页面跳到首页：等待者拿到成功，不算旧会话、不算失败', () async {
      final controller = CaptchaController();
      addTearDown(controller.dispose);
      controller.markLoaded();
      final result = controller.beginLoginWait();
      expect(controller.loginInFlight, isTrue);
      // 真实日志里出现的就是这一步：提交后站点把页面跳到了首页。
      await controller.finishLoginIfWaiting(Uri.parse('https://hanime1.me/'));
      final attempt = await result;
      expect(attempt.outcome, LoginOutcome.success);
      expect(controller.sessionStale, isFalse, reason: '登录成功不能被误判成旧会话');
      expect(controller.failed, isFalse, reason: '登录成功不算失败');
      expect(controller.loginInFlight, isFalse, reason: '等待结束后不再处于提交中');
    });

    test('提交后仍停在登录页：读页面提示并分类，等待者一定拿到结果', () async {
      final controller = CaptchaController();
      addTearDown(controller.dispose);
      controller.markLoaded();
      final result = controller.beginLoginWait();
      await controller.finishLoginIfWaiting(Uri.parse('https://hanime1.me/login'));
      final attempt = await result;
      expect(attempt.outcome, isNot(LoginOutcome.success));
      expect(controller.loginInFlight, isFalse);
    });

    test('没在等提交时收尾不会有任何副作用', () async {
      final controller = CaptchaController();
      addTearDown(controller.dispose);
      controller.markLoaded();
      await controller.finishLoginIfWaiting(Uri.parse('https://hanime1.me/'));
      expect(controller.failed, isFalse);
      expect(controller.sessionStale, isFalse);
    });
  });
}
