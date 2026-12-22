import 'dart:ffi';
import 'dart:io';

/// 屏幕常亮（参考实现 阅读设置里的「屏幕休眠：默认 / 10 分钟 / 永不息屏」）。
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
  var _legacyEnabled = false;
  var _refCount = 0;

  static const _esContinuous = 0x80000000;
  static const _esSystemRequired = 0x00000001;
  static const _esDisplayRequired = 0x00000002;

  int Function(int)? _setThreadExecutionState;

  /// 当前是否正处于屏幕常亮保活状态（供单测与诊断观测）。
  bool get isHeld => _legacyEnabled || _refCount > 0;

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

  /// 增加一层屏幕常亮计数（播放视频、投屏等场景使用，需与 [release] 成对调用）。
  void acquire() {
    _refCount++;
    _apply();
  }

  /// 释放一层屏幕常亮计数，所有持有者都释放且旧接口未开启时恢复系统休眠策略。
  void release() {
    if (_refCount > 0) _refCount--;
    _apply();
  }

  /// 开 / 关屏幕常亮（阅读器等单开关入口使用）。重复调用同一状态是幂等的。
  void setEnabled(bool enabled) {
    if (_legacyEnabled == enabled) return;
    _legacyEnabled = enabled;
    _apply();
  }

  void _apply() {
    final enabled = isHeld;
    if (_active == enabled) return;
    final fn = _resolve();
    if (fn == null) {
      _active = enabled;
      return;
    }
    try {
      if (enabled) {
        fn(_esContinuous | _esSystemRequired | _esDisplayRequired);
      } else {
        fn(_esContinuous);
      }
      _active = enabled;
    } catch (_) {
      // 拿不到 API 就当不支持，不要让阅读器或播放器因为省电设置崩掉。
    }
  }
}
