import 'dart:convert' show jsonDecode;

import '../../domain/models/account.dart';

/// 在已经登录的站点页面上读账号资料：站上的 ID、昵称、邮箱、头像和加入时间。
///
/// 保存后靠抓首页找用户入口来取资料，首页被站点的防护拦一下就取不到，名字只能显示占位。
/// 登录后的页面已经过了防护，顺手把资料读走；抓取成不成功都不影响显示。
const accountProfileScript = r"""
(function () {
  function text(selector) {
    var node = document.querySelector(selector);
    return node ? (node.textContent || '').trim() : '';
  }
  function value(selector) {
    var node = document.querySelector(selector);
    return node && node.value ? String(node.value).trim() : '';
  }
  var trigger = document.querySelector('#user-modal-trigger');
  var id = /\/user\/(\d+)/.exec(trigger ? (trigger.getAttribute('href') || '') : '');
  var avatar = document.querySelector('#user-modal-dp-wrapper img, .profile-avatar-wrapper img, .user-avatar img, img#playlist-avatar');
  return JSON.stringify({
    id: (id ? id[1] : '') || text('.profile-sub-stats-id').replace(/\D+/g, ''),
    name: value('input[name="name"]') || text('#user-modal-name') || text('.profile-display-name'),
    email: value('input[name="email"]'),
    avatarUrl: avatar ? avatar.src : '',
    joinedLabel: text('#user-modal-created')
  });
})()
""";

/// 把脚本的结果变成账号资料。
///
/// [result] 是脚本返回的 JSON 字符串，或者已经解码过的对象。三样关键的都没读到时返回空。
Account? parseAccountProfile(Object? result) {
  final decoded = result is String ? (result.isEmpty ? null : jsonDecode(result)) : result;
  if (decoded is! Map) return null;
  String? take(String key) {
    final value = decoded[key];
    return value is String && value.trim().isNotEmpty ? value.trim() : null;
  }
  final id = take('id');
  final name = take('name');
  final email = take('email');
  if (id == null && name == null && email == null) return null;
  return Account(cookie: '', id: id, name: name, email: email, avatarUrl: take('avatarUrl'), joinedLabel: take('joinedLabel'));
}
