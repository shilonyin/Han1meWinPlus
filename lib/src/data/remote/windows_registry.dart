import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Windows 注册表 FFI 直读工具。
///
/// 替代冷启动和网络刷新路径里的 `Process.run('reg', ...)` / `Process.runSync`：
/// 单次拉起 `reg.exe` 在 Windows + 安全软件环境下需 20–50ms，而直接调用
/// `advapi32.dll` 的 `RegGetValueW` 耗时低于 0.1ms，且不产生任何子进程。
abstract final class WindowsRegistry {
  /// `HKEY_CURRENT_USER` 预定义根键句柄。
  static const int hkeyCurrentUser = 0x80000001;

  /// `HKEY_LOCAL_MACHINE` 预定义根键句柄。
  static const int hkeyLocalMachine = 0x80000002;

  static const int _rrfRtRegSz = 0x00000002;
  static const int _rrfRtRegDword = 0x00000010;
  static const int _errorSuccess = 0;

  static _RegGetValueWDart? _regGetValueW;
  static bool _loadAttempted = false;

  static _RegGetValueWDart? _resolve() {
    if (!Platform.isWindows) return null;
    if (_loadAttempted) return _regGetValueW;
    _loadAttempted = true;
    try {
      final advapi = DynamicLibrary.open('advapi32.dll');
      _regGetValueW = advapi
          .lookupFunction<_RegGetValueWNative, _RegGetValueWDart>(
            'RegGetValueW',
          );
    } catch (_) {
      _regGetValueW = null;
    }
    return _regGetValueW;
  }

  /// 读取指定注册表键下的 `REG_DWORD` 整数值；不存在或失败返回 null。
  static int? readDword(int rootKey, String subKey, String valueName) {
    final fn = _resolve();
    if (fn == null) return null;
    final subKeyPtr = subKey.toNativeUtf16();
    final valuePtr = valueName.toNativeUtf16();
    final dataPtr = calloc<Uint32>();
    final sizePtr = calloc<Uint32>()..value = sizeOf<Uint32>();
    try {
      final status = fn(
        rootKey,
        subKeyPtr,
        valuePtr,
        _rrfRtRegDword,
        nullptr,
        dataPtr.cast<Void>(),
        sizePtr,
      );
      if (status != _errorSuccess) return null;
      return dataPtr.value;
    } finally {
      calloc.free(subKeyPtr);
      calloc.free(valuePtr);
      calloc.free(dataPtr);
      calloc.free(sizePtr);
    }
  }

  /// 读取指定注册表键下的 `REG_SZ` 字符串值；不存在或失败返回 null。
  static String? readString(int rootKey, String subKey, String valueName) {
    final fn = _resolve();
    if (fn == null) return null;
    final subKeyPtr = subKey.toNativeUtf16();
    final valuePtr = valueName.toNativeUtf16();
    final sizePtr = calloc<Uint32>()..value = 0;
    try {
      // 首次查询所需缓冲区字节数。
      final probe = fn(
        rootKey,
        subKeyPtr,
        valuePtr,
        _rrfRtRegSz,
        nullptr,
        nullptr,
        sizePtr,
      );
      final bytes = sizePtr.value;
      if (probe != _errorSuccess || bytes <= 0 || bytes > 65536) return null;
      final buffer = calloc<Uint8>(bytes);
      try {
        final status = fn(
          rootKey,
          subKeyPtr,
          valuePtr,
          _rrfRtRegSz,
          nullptr,
          buffer.cast<Void>(),
          sizePtr,
        );
        if (status != _errorSuccess) return null;
        return buffer.cast<Utf16>().toDartString().trim();
      } finally {
        calloc.free(buffer);
      }
    } finally {
      calloc.free(subKeyPtr);
      calloc.free(valuePtr);
      calloc.free(sizePtr);
    }
  }
}

typedef _RegGetValueWNative =
    Int32 Function(
      IntPtr hkey,
      Pointer<Utf16> lpSubKey,
      Pointer<Utf16> lpValue,
      Uint32 dwFlags,
      Pointer<Uint32> pdwType,
      Pointer<Void> pvData,
      Pointer<Uint32> pcbData,
    );

typedef _RegGetValueWDart =
    int Function(
      int hkey,
      Pointer<Utf16> lpSubKey,
      Pointer<Utf16> lpValue,
      int dwFlags,
      Pointer<Uint32> pdwType,
      Pointer<Void> pvData,
      Pointer<Uint32> pcbData,
    );
