import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('失焦窗口的首个点击会继续传给 Flutter 子窗口', () {
    final source = File('windows/runner/main.cpp').readAsStringSync();
    expect(source, contains('WM_MOUSEACTIVATE'));
    expect(source, contains('return MA_ACTIVATE;'));
  });
}
