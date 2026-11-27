import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

/// 直连提交账号密码的结果。
enum LoginOutcome {
  /// 登录成功，会话已经存进网络客户端。
  success,

  /// 邮箱或密码不对。
  wrongCredentials,

  /// 人机验证还没做：对话框里就放着站点的验证控件，先把它勾上。
  captchaPending,

  /// 站点要求带上人机验证的结果，而这次提交没带。要转去站点的登录页完成。
  captchaRequired,

  /// 被站点的防护拦在门外。
  cloudflareBlocked,

  /// 连不上、接口报错，或拿不准的情况。
  unknown,
}

/// 一次登录尝试的结论：结果类别，以及站点给出的提示原文（有的话）。
class LoginAttempt {
  const LoginAttempt(this.outcome, this.message);

  final LoginOutcome outcome;
  final String? message;

  @override
  String toString() => 'LoginAttempt(${outcome.name}${message == null ? '' : ', $message'})';
}

/// 按登录接口的响应判断这次提交的结果。
///
/// 登录成功时站点会带着新会话跳回首页；被拒时跳回登录页，并把原因写在页面上。
/// 密码错误和没有带人机验证的结果都表现为回到登录页，只能靠页面上的提示文字区分。
/// 站点的登录页一直带着人机验证控件，认不出原因时按「需要验证」处理，由上层转去站点登录页。
LoginAttempt classifyLoginResponse({required int statusCode, required String landedPath, required String body}) {
  if (statusCode >= 400) return LoginAttempt(LoginOutcome.unknown, 'HTTP $statusCode');
  final document = html_parser.parse(body);
  final backToLogin = landedPath.startsWith('/login');
  final stillLoginForm = document.querySelector('input[name="password"]') != null;
  if (!backToLogin && !stillLoginForm) return const LoginAttempt(LoginOutcome.success, null);
  final message = _errorText(document);
  if (_captchaWords.hasMatch(message)) return LoginAttempt(LoginOutcome.captchaRequired, message);
  if (_credentialWords.hasMatch(message)) return LoginAttempt(LoginOutcome.wrongCredentials, message);
  return LoginAttempt(LoginOutcome.captchaRequired, message.isEmpty ? null : message);
}

/// 站点写在登录页上的错误提示。每个输入框下面有一条提示位，空的不算。
String _errorText(dom.Document document) => document
    .querySelectorAll('.invalid-feedback, .alert, .help-block, [role="alert"], .error-message')
    .map((node) => node.text.trim())
    .where((text) => text.isNotEmpty)
    .toSet()
    .join('；');

/// 人机验证相关的提示。站点是繁体中文界面，英文留作回退。
final RegExp _captchaWords = RegExp(r'captcha|驗證|验证|人機|人机|機器|robot', caseSensitive: false);

/// 邮箱或密码不对的提示。
final RegExp _credentialWords = RegExp(
  r'credential|do not match|password|e-?mail|密[碼码]|帳[號号]|郵[箱件]|憑據|凭据|不符|不匹配|不存在|錯誤|错误',
  caseSensitive: false,
);
