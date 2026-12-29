import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 守住 Windows 渲染后端的选择。
///
/// Flutter 3.35 起 Windows 默认走 Impeller，而 Impeller 在 Windows 上不做 raster cache：
/// 窗口最大化后整屏约 800 万像素每帧重新光栅化，滚动 raster 会冲到上百毫秒。
/// `windows/runner/main.cpp` 里显式关闭了 Impeller（改走 Skia）来避免这个问题。
///
/// 升级 Flutter 时如果这个文件被模板覆盖，滚动会重新变卡且很难立刻联想到原因，
/// 所以用这条测试把它钉住。背景与实测数据见 docs/performance.md。
void main() {
  test('Windows 构建保留纹理回调保护，迟到回调不能读取下一代纹理', () {
    final build = File('windows/CMakeLists.txt').readAsStringSync();
    expect(build, contains('include(runner/video_texture.cmake)'));
    final patch = File('windows/runner/video_texture.cmake').readAsStringSync();
    expect(patch, contains('media_kit_video_plugin'));
    expect(patch, contains('textures_.find(texture_id_)'));
    expect(patch, contains('pixel_buffer_textures_.find(texture_id_)'));
    expect(patch, contains('it->second.get() == expected'));
    expect(patch, contains('texture_id_ = registered_id'));
    expect(patch, contains('FATAL_ERROR'));
  });

  test('Windows runner 显式关闭 Impeller，走 Skia', () {
    final source = File('windows/runner/main.cpp').readAsStringSync();
    expect(
      source.contains('set_impeller_switch'),
      isTrue,
      reason: 'main.cpp 缺少 set_impeller_switch，可能被 Flutter 模板覆盖了',
    );
    expect(
      source.contains('ImpellerSwitch::Disabled'),
      isTrue,
      reason: '必须显式 Disabled；默认值在 Windows 上是 Impeller，会导致最大化滚动掉帧',
    );
  });
}
