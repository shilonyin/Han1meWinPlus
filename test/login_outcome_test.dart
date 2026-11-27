// 登录接口响应的判定：成功、密码不对、要求人机验证、拿不准。
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/remote/login_outcome.dart';

/// 站点登录页的骨架：有密码输入框就算还是登录表单。
const _loginForm = '<form><input name="email"><input name="password"></form>';
const _home = '<html><body><div id="user-modal-trigger"></div></body></html>';

void main() {
  LoginAttempt classify({int status = 200, String path = '/', String body = _home}) =>
      classifyLoginResponse(statusCode: status, landedPath: path, body: body);

  test('带着会话跳回首页：登录成功', () {
    expect(classify().outcome, LoginOutcome.success);
    expect(classify(path: '/').outcome, LoginOutcome.success);
  });

  test('停在登录页、页面上没有提示：站点带着人机验证控件，按需要验证处理', () {
    final attempt = classify(path: '/login', body: _loginForm);
    expect(attempt.outcome, LoginOutcome.captchaRequired);
    expect(attempt.message, isNull);
  });

  test('停在登录页、写着凭据不匹配：邮箱或密码不对，提示原文带回去', () {
    final attempt = classify(
      path: '/login',
      body: '$_loginForm<div class="invalid-feedback">這些憑據與我們的記錄不符</div>',
    );
    expect(attempt.outcome, LoginOutcome.wrongCredentials);
    expect(attempt.message, '這些憑據與我們的記錄不符');
  });

  test('提示里先说到验证：需要人机验证，哪怕后面也带了「密碼」两个字', () {
    final attempt = classify(path: '/login', body: '$_loginForm<div class="alert alert-danger">人機驗證失敗，請確認後重新輸入密碼</div>');
    expect(attempt.outcome, LoginOutcome.captchaRequired);
  });

  test('空的提示位不算提示', () {
    final attempt = classify(path: '/login', body: '$_loginForm<div class="invalid-feedback">   </div>');
    expect(attempt.message, isNull);
    expect(attempt.outcome, LoginOutcome.captchaRequired);
  });

  test('地址以 /login 开头也算回到登录页', () {
    expect(classify(path: '/login/', body: _loginForm).outcome, LoginOutcome.captchaRequired);
  });

  test('接口报错：拿不准，不冒充密码错误', () {
    final attempt = classify(status: 500, path: '/login', body: _loginForm);
    expect(attempt.outcome, LoginOutcome.unknown);
    expect(attempt.message, 'HTTP 500');
  });

  test('没跳回登录页、页面也不是登录表单，哪怕地址奇怪也算成功', () {
    expect(classify(path: '').outcome, LoginOutcome.success);
  });
}
