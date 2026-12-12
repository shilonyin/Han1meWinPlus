import 'dart:async';

import 'package:flutter/material.dart';

/// 先跑完一趟异步的清场，再建里面的东西；[attempt] 变了就重新跑一趟。
///
/// 登录页用它来「先清掉 WebView 里的本站会话，再建网页」。
/// 已登录时网页带着现成的会话去开 `/login`，站点会直接把它重定向回首页，
/// 登录表单根本出不来。清场必须在**建网页之前**做完：
/// `initialUrlRequest` 在创建时就发出去了。
///
/// **不能用 `FutureBuilder` 顶替**：`async` 函数每次返回的都是**新的** Future 对象，
/// `FutureBuilder.didUpdateWidget` 靠 `identical` 判断 future 变没变，看到「变了」就
/// 重新订阅，完成后再 `setState` —— 于是 rebuild → 新 Future → 再订阅 → 无限循环。
/// 实测每 40~55ms 建一次网页，两分钟建了 2450 次，验证窗永远加载不出来。
/// 这里用状态驱动：清场只发一次，清完 `setState` 一次，之后 rebuild 不会再发。
class SessionGate extends StatefulWidget {
  const SessionGate({super.key, required this.attempt, required this.clear, required this.builder});

  /// 第几次尝试。变了就重新清场（重试换了一块新网页，不清还会带着旧会话）。
  final int attempt;

  /// 清场的那一趟。抛异常也照常往下走：清不掉只是回到旧行为，不能把用户堵死在空白上。
  final Future<void> Function() clear;

  /// 清场完成后才建的东西。
  final Widget Function() builder;

  @override
  State<SessionGate> createState() => _SessionGateState();
}

class _SessionGateState extends State<SessionGate> {
  bool _cleared = false;
  int _clearingFor = -1;

  /// 建好的那一块，缓存着。
  ///
  /// **不能每次 build 都重调 [SessionGate.builder]**：外面的验证窗每秒被网页那边
  /// 报上来的状态重建好几次，每次都新建一块 `InAppWebView`，
  /// 就是每帧换一块网页 —— 网页永远加载不出来。
  /// 这里只建一次，rebuild 复用同一棵子树。
  Widget? _child;

  @override
  Widget build(BuildContext context) {
    if (_clearingFor != widget.attempt) {
      // 新的尝试：先回到「没清」的状态，这一帧不给网页。
      _cleared = false;
      _child = null;
      _clearingFor = widget.attempt;
      unawaited(_run(widget.attempt));
      return const SizedBox.shrink();
    }
    if (!_cleared) return const SizedBox.shrink();
    return _child ??= widget.builder();
  }

  /// [attempt] 是发起时的那一次：跑完时如果已经换过尝试，这一趟的结果就不算数。
  Future<void> _run(int attempt) async {
    try {
      await widget.clear();
    } catch (_) {
      // 清场失败不该拦住后面的东西。
    }
    if (!mounted || _clearingFor != attempt) return;
    setState(() => _cleared = true);
  }
}
