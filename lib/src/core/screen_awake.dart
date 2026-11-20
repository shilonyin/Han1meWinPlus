import 'dart:ffi';
import 'dart:io';

/// 屏幕常亮（Cmbok 2.0.12 阅读设置里的「屏幕休眠：默认 / 10 分钟 / 永不息屏」）。
///
/// Windows 用 kernel32 的 `SetThreadExecutionState`：
/// - 传 `ES_CONTINUOUS | ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED` 阻止息屏；
/// - 传 `ES_CONTINUOUS` 恢复正常电源行为。
/// 其它平台直接 no-op（这个项目只发 Windows）。
class ScreenAwake {
  ScreenAwake._();

  static final _instance = ScreenAwake._();
  static ScreenAwake get instance => _instance;

  var _active = false;

  static const _esContinuous = 0x80000000;
  static const _esSystemRequired = 0x00000001;
  static const _esDisplayRequired = 0x00000002;

  int Function(int)? _setThreadExecutionState;

  int Function(int)? _resolve() {
    if (_setThreadExecutionState != null) return _setThreadExecutionState;
    if (!Platform.isWindows) return null;
    try {
      final kernel32 = DynamicLibrary.open('kernel32.dll');
      final fn = kernel32.lookupFunction<Uint32 Function(Uint32), int Function(int)>(
        'SetThreadExecutionState',
      );
      _setThreadExecutionState = fn;
      return fn;
    } catch (_) {
      return null;
    }
  }

  /// 开 / 关屏幕常亮。重复调用同一状态是幂等的。
  void setEnabled(bool enabled) {
    if (_active == enabled) return;
    final fn = _resolve();
    if (fn == null) return;
    try {
      if (enabled) {
        fn(_esContinuous | _esSystemRequired | _esDisplayRequired);
      } else {
        fn(_esContinuous);
      }
      _active = enabled;
    } catch (_) {
      // 拿不到 API 就当不支持，不要让阅读器因为省电设置崩掉。
    }
  }
}
