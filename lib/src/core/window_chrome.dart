import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

/// Windows 任务栏图标进度条状态（映射 COM `ITaskbarList3::SetProgressState`）。
enum TaskbarProgressState { none, indeterminate, normal, paused, error }

/// Commands for the native window, used by the in-app title bar.
///
/// The Windows runner shows the window as soon as it is created so that the
/// startup splash covers engine boot. That means the title bar style cannot be
/// chosen by the runner and has to be applied from Dart instead.
///
/// `ensureInitialized` is what binds the plugin to the top level window (the
/// runner parents the Flutter view to its own window), so it has to run before
/// any other command, including the first style change.
class WindowChrome {
  WindowChrome._();

  /// window_manager only ships desktop implementations.
  static bool get isSupported => Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  /// Lets immersive pages (the full screen player) hide the in-app title bar.
  static final ValueNotifier<bool> visible = ValueNotifier(true);

  /// 只隐藏最小化 / 最大化 / 关闭三个按钮，**保留标题栏拖拽窄带**。
  /// 阅读器用它：按钮不显示、窗口仍能拖动。不能用 [visible]，那会把整条栏
  /// 连同 `startDragging` 一起删掉，窗口就拖不动了。
  static final ValueNotifier<bool> windowButtonsVisible = ValueNotifier(true);

  /// 当前有几层阅读器在栈上。
  ///
  /// 切章用 `pushReplacement`：旧页面的 dispose 会晚于新页面的 initState，
  /// 直接「dispose 就恢复按钮」会把刚隐藏的按钮又放出来。用计数只在
  /// 最后一个阅读器退出时才恢复。
  static int _readerLayers = 0;

  static void enterReader() {
    _readerLayers += 1;
    windowButtonsVisible.value = false;
  }

  static void exitReader() {
    if (_readerLayers > 0) _readerLayers -= 1;
    if (_readerLayers == 0) windowButtonsVisible.value = true;
  }


  /// 独立播放窗口正处于画中画小窗状态（见 PlayWindowTitleBar 的画中画按钮）。
  ///
  /// 窗口级外壳（[AppWindowFrame]）据此把标题栏从「占位」换成「半透明浮层」，
  /// 让视频铺满整窗——这是画中画小窗该有的样子：控件浮在画面上，而不是把画面
  /// 挤掉一条。原先只有 PlayWindowTitleBar 自己知道这个状态，外壳读不到，
  /// 所以标题栏只能占位。
  static final ValueNotifier<bool> pipMode = ValueNotifier(false);

  /// 正在显示沉浸页（播放页）时为真：应用内标题栏也跟着走深色，
  /// 免得浅色主题下出现「浅色标题栏 + 全黑播放页」的割裂感。
  ///
  /// 播放页之间会用 `pushReplacement` 互跳（下一集 / 换集），新旧页面的
  /// initState / dispose 顺序不确定，所以用计数而不是布尔值。
  static final ValueNotifier<bool> immersivePage = ValueNotifier(false);
  static int _immersivePages = 0;

  static void enterImmersivePage() {
    _immersivePages++;
    _syncNotifier(immersivePage, () => _immersivePages > 0);
  }

  static void leaveImmersivePage() {
    if (_immersivePages > 0) _immersivePages--;
    _syncNotifier(immersivePage, () => _immersivePages > 0);
  }

  /// 当前顶栏压暗浮在深色渐变遮罩之上时为真。
  ///
  /// 浅色主题下首页、阅读页、搜索分类页等自带 Hero 压暗顶栏（`AppTopNavBar(overlay: true)`），
  /// 顶栏自身已铺设暗幕并使用纯白文字；右上角三个窗口按钮需同步切为浅色图标，
  /// 否则深黑图标会隐入深色渐变里看不清。用引用计数防切页竞态。
  static final ValueNotifier<bool> darkOverlayChrome = ValueNotifier(false);
  static int _darkOverlayChrome = 0;

  /// 登记一层压暗浮层顶栏，使窗口控制按钮自动使用高对比度浅色前景。
  static void enterDarkOverlayChrome() {
    _darkOverlayChrome++;
    _syncNotifier(darkOverlayChrome, () => _darkOverlayChrome > 0);
  }

  /// 归还一层压暗浮层顶栏计数，计数归零时恢复跟随应用主题。
  static void leaveDarkOverlayChrome() {
    if (_darkOverlayChrome > 0) _darkOverlayChrome--;
    _syncNotifier(darkOverlayChrome, () => _darkOverlayChrome > 0);
  }

  static void _syncNotifier(ValueNotifier<bool> notifier, bool Function() read) {
    final next = read();
    if (notifier.value == next) return;
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        notifier.value = read();
      });
    } else {
      notifier.value = next;
    }
  }

  /// Windows 侧切换标题栏样式的通道，由 runner 提供（`windows/runner/main.cpp`）。
  ///
  /// 不用 window_manager 的 `setTitleBarStyle`：那条路径在 **窗口已经显示之后**
  /// 才改客户区，把 39px 高的标题栏一次折进客户区，窗口外框不动、画面猛地向外
  /// 弹一截，看起来就是「边缘闪一下」。runner 在自己的 WM_NCCALCSIZE 里按同一套
  /// 算式处理，并且**在窗口创建前**就读好 setting.json，所以启动时根本不存在这次
  /// 跳变；这里的调用只在用户于设置里手动改开关时才发生。
  ///
  /// 其它平台没有这个通道，继续用 window_manager。
  static const MethodChannel _titleBarChannel = MethodChannel('han1me/window');

  static Future<void> bind() async {
    if (!isSupported) return;
    try {
      await windowManager.ensureInitialized();
    } catch (error) {
      debugPrint('[window] initialisation failed: $error');
    }
  }

  /// Switches between the system title bar and the in-app one. Safe to call on
  /// every settings change, and at startup to apply the persisted preference.
  static Future<void> setUseSystemTitleBar(bool value) async {
    if (!isSupported) return;
    if (Platform.isWindows) {
      try {
        await _titleBarChannel.invokeMethod<void>('setUseSystemTitleBar', value);
        return;
      } on MissingPluginException {
        // 没有 runner 通道（例如测试环境 / 非标准 runner）：退回插件实现。
      } catch (error) {
        debugPrint('[window] title bar style failed: $error');
        return;
      }
    }
    await bind();
    try {
      await windowManager.setTitleBarStyle(value ? TitleBarStyle.normal : TitleBarStyle.hidden);
    } catch (error) {
      debugPrint('[window] title bar style failed: $error');
    }
  }

  static bool? _lastWindowThemeDark;
  static String? _lastTaskbarSignature;
  static void Function(String action)? _onMediaControl;
  static void Function(List<String> paths)? _onFilesDropped;
  static bool _nativeEventsBound = false;

  /// 注册来自 Windows 原生 runner 的回调（系统媒体键/任务栏缩略图按钮与原生文件拖放）。
  static void setNativeEventHandlers({
    void Function(String action)? onMediaControl,
    void Function(List<String> paths)? onFilesDropped,
  }) {
    _onMediaControl = onMediaControl;
    _onFilesDropped = onFilesDropped;
    if (!isSupported || !Platform.isWindows || _nativeEventsBound) return;
    _nativeEventsBound = true;
    _titleBarChannel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'mediaControl':
          final action = call.arguments as String?;
          if (action != null && action.isNotEmpty) {
            _onMediaControl?.call(action);
          }
        case 'filesDropped':
          final raw = call.arguments as List?;
          final paths = raw?.whereType<String>().toList(growable: false);
          if (paths != null && paths.isNotEmpty) {
            _onFilesDropped?.call(paths);
          }
      }
    });
  }

  /// 更新 Windows 任务栏图标上的原生下载进度条（带去重防抖）。
  static Future<void> setTaskbarProgress(
    TaskbarProgressState state, {
    int completed = 0,
    int total = 100,
  }) async {
    if (!isSupported || !Platform.isWindows) return;
    final clampedTotal = total <= 0 ? 100 : total;
    final clampedCompleted = completed.clamp(0, clampedTotal);
    final signature = '${state.name}|$clampedCompleted|$clampedTotal';
    if (_lastTaskbarSignature == signature) return;
    _lastTaskbarSignature = signature;
    try {
      await _titleBarChannel.invokeMethod<void>('setTaskbarProgress', {
        'state': state.name,
        'completed': clampedCompleted,
        'total': clampedTotal,
      });
    } on MissingPluginException {
      // 测试环境 / 非标准 runner 静默忽略。
    } catch (error) {
      debugPrint('[window] taskbar progress failed: $error');
    }
  }

  /// 窗口边框 / 沉浸式标题栏色调跟随**应用实际主题**。runner 启动时按系统
  /// 偏好设了一次，若应用内强制浅色而系统偏好深色，右边会残留一圈深色描边。
  /// 只在明暗真的变化时发一次，避免每次 build 都刷通道。
  static Future<void> syncWindowTheme(bool dark) async {
    if (!isSupported || !Platform.isWindows) return;
    if (_lastWindowThemeDark == dark) return;
    _lastWindowThemeDark = dark;
    try {
      await _titleBarChannel.invokeMethod<void>('setWindowTheme', dark);
    } on MissingPluginException {
      // 测试 / 非标准 runner 没有该通道，忽略即可。
    } catch (error) {
      debugPrint('[window] theme colour failed: $error');
    }
  }

  static Future<void> minimize() => _run((manager) => manager.minimize());

  /// 显示 / 隐藏切换：给全局热键用。隐藏后再按键时先显示再聚焦，
  /// 否则窗口只会出现在别的应用后面。
  static Future<void> toggleVisible() => _run((manager) async {
        if (await manager.isVisible()) {
          await manager.hide();
        } else {
          await manager.show();
          await manager.focus();
        }
      });

  /// 把窗口拉到前台（可能正收在托盘里）：投屏推片时用它把界面唤回来。
  static Future<void> reveal() => _run((manager) async {
        if (!await manager.isVisible()) await manager.show();
        await manager.focus();
      });

  /// 进入全屏前的窗口状态，退出时用来自己还原。
  static Rect? _boundsBeforeFullScreen;
  static bool _maximizedBeforeFullScreen = false;

  /// 视频全屏：让窗口真正全屏（覆盖任务栏），同时收起应用内标题栏。
  ///
  /// 只用 [visible] 隐藏标题栏的话，画面只是“铺满这个窗口”，窗口本身还在，
  /// 所以在桌面上必须再调 setFullScreen。
  ///
  /// 但插件自己那套“全屏/还原”在不同状态下不靠谱：进入前是最大化时它会先把窗口
  /// 去掉边框（于是窗口先变回普通大小），退出时按「是否最大化」分支还原，
  /// 结果就是窗口停在“铺满屏幕但并不是最大化”的状态——尺寸与进全屏前不一致，
  /// 界面就按大窗口布局、右侧空一大片，看起来像界面坏了。所以这里自己把状态
  /// 记下来，退出时强制还原到位。
  static Future<void> setFullscreen(bool value) async {
    visible.value = !value;
    if (!isSupported) return;
    await bind();
    try {
      if (value) {
        _maximizedBeforeFullScreen = await windowManager.isMaximized();
        _boundsBeforeFullScreen = _maximizedBeforeFullScreen ? null : await windowManager.getBounds();
        await windowManager.setFullScreen(true);
      } else {
        await windowManager.setFullScreen(false);
        if (_maximizedBeforeFullScreen) {
          if (!await windowManager.isMaximized()) await windowManager.maximize();
        } else {
          final bounds = _boundsBeforeFullScreen;
          if (bounds != null && !await _matchesBounds(bounds)) await windowManager.setBounds(bounds);
        }
        _boundsBeforeFullScreen = null;
        _maximizedBeforeFullScreen = false;
      }
    } catch (error) {
      debugPrint('[window] full screen failed: $error');
    }
  }

  /// 当前窗口矩形是否已经（近似）是 [expected]；容差 2 逻辑像素。
  static Future<bool> _matchesBounds(Rect expected) async {
    try {
      final current = await windowManager.getBounds();
      return (current.left - expected.left).abs() <= 2 &&
          (current.top - expected.top).abs() <= 2 &&
          (current.width - expected.width).abs() <= 2 &&
          (current.height - expected.height).abs() <= 2;
    } catch (_) {
      // 读不到就当作已经对上了，不要多做动作。
      return true;
    }
  }

  static Future<void> close() => _run((manager) => manager.close());

  /// 当前是否正处于已确认的静默关窗交接（如自动更新、托盘菜单退出）。
  ///
  /// 置为真时主窗口的 `AppLifecycleListener.onExitRequested` 直接放行，
  /// 不再弹出「确定退出吗」阻塞更新倒计时或锁死更新弹窗。
  static bool _closingAfterSaving = false;

  /// 主窗口收到 `WM_CLOSE` 转交的退出询问时据此判断是否跳过确认弹窗。
  static bool get isClosingAfterSaving => _closingAfterSaving;

  /// 仅测试用：重置静默关窗状态，防止用例间相互污染。
  @visibleForTesting
  static void resetClosingAfterSavingForTest() {
    _closingAfterSaving = false;
  }

  // window_manager.destroy 在 Windows 上只投递 WM_QUIT，会跳过 runner 的 WM_DESTROY。
  // 保存完进度后解除关闭拦截，再让窗口按正常顺序释放引擎。
  static Future<void> closeAfterSaving() async {
    _closingAfterSaving = true;
    try {
      await bind();
      await windowManager.setPreventClose(false);
      await windowManager.close();
    } catch (_) {
      _closingAfterSaving = false;
      rethrow;
    }
  }

  static Future<void> startDragging() => _run((manager) => manager.startDragging());

  /// 窗口置顶开关（播放窗口标题栏的「置顶」按钮）。
  ///
  /// 失败时返回 false，调用方据此不要把按钮画成已开启的状态。
  static Future<bool> setAlwaysOnTop(bool value) async {
    if (!isSupported) return false;
    await bind();
    try {
      await windowManager.setAlwaysOnTop(value);
      return true;
    } catch (error) {
      debugPrint('[window] setAlwaysOnTop($value) failed: $error');
      return false;
    }
  }

  /// 窗口尺寸：读当前值 / 设为指定值（画中画小窗要在这里做缩放与还原）。
  static Future<Rect?> getBounds() async {
    if (!isSupported) return null;
    await bind();
    try {
      return await windowManager.getBounds();
    } catch (error) {
      debugPrint('[window] getBounds failed: $error');
      return null;
    }
  }

  static Future<bool> setBounds(Rect bounds) async {
    if (!isSupported) return false;
    await bind();
    try {
      await windowManager.setBounds(bounds);
      return true;
    } catch (error) {
      debugPrint('[window] setBounds failed: $error');
      return false;
    }
  }

  /// 窗口正常态的最小尺寸，按**客户区**算（逻辑像素）。
  ///
  /// 窗口缩到比它更小，界面就不完整：
  ///
  /// - 宽 1080：取的是英文界面。顶栏六个导航项是一排纯文字，中文只占 342，
  ///   英文单词长，默认字号下要 427，窗口不到 978 宽后面几项就被挤出视口，
  ///   不横向滚动就点不到。1080 留出的余量够字体放大到 1.3 倍仍放得下。
  /// - 高 600：最短边不足 600 时外壳会收起顶栏改用抽屉（见 `AppShell`），
  ///   桌面窗口缩到那儿会突然没了导航。
  ///
  /// 小窗态（迷你窗口、画中画）不受它限制，见 [releaseMinimumSize]。
  static const Size minimumClientSize = Size(1080, 600);

  /// 设定窗口的最小尺寸，按**客户区**算；传 [Size.zero] 解除。
  ///
  /// 走 runner 的通道而不是 `windowManager.setMinimumSize`。
  /// runner 在把 `WM_GETMINMAXINFO` 转给插件之前写下限，按客户区换算成外框尺寸，
  /// 缩放比例取窗口当前的 DPI。
  /// 插件那份记的是调用时的缩放比例，窗口拖到另一块 DPI 不同的屏幕后就不对了。
  static Future<void> setMinimumSize(Size size) async {
    if (!isSupported) return;
    if (Platform.isWindows) {
      try {
        await _titleBarChannel.invokeMethod<void>('setMinimumSize', {
          'width': size.width,
          'height': size.height,
        });
        return;
      } on MissingPluginException {
        // 没有 runner 通道（测试环境 / 非标准 runner）：退回插件实现。
      } catch (error) {
        debugPrint('[window] minimum size failed: $error');
        return;
      }
    }
    await bind();
    try {
      await windowManager.setMinimumSize(size);
    } catch (error) {
      debugPrint('[window] minimum size failed: $error');
    }
  }

  /// 回到正常态的最小尺寸：启动时，以及退出迷你窗口 / 画中画时。
  static Future<void> applyMinimumSize() =>
      setMinimumSize(minimumClientSize);

  /// 解除最小尺寸，窗口才缩得进迷你窗口 / 画中画。
  ///
  /// 解除后不是没有下限，而是退回 runner 里的兜底值，它刚好在小窗尺寸之下。
  static Future<void> releaseMinimumSize() => setMinimumSize(Size.zero);

  /// 主显示器的工作区（去掉任务栏），供画中画小窗贴右下角用。
  ///
  /// 用 screen_retriever 的 `visiblePosition` / `visibleSize`：那是排除任务栏后的
  /// 可用区域（`size` 是整块屏幕，贴右下角会被任务栏遮住）。拿不到就返回 null，
  /// 调用方回退到「相对当前窗口」定位。
  static Future<Rect?> workArea() async {
    if (!isSupported) return null;
    try {
      final display = await screenRetriever.getPrimaryDisplay();
      final origin = display.visiblePosition;
      final size = display.visibleSize ?? display.size;
      if (origin == null) return null;
      return Rect.fromLTWH(origin.dx, origin.dy, size.width, size.height);
    } catch (error) {
      debugPrint('[window] workArea failed: $error');
      return null;
    }
  }

  static Future<void> toggleMaximize() => _run((manager) async {
        if (await manager.isMaximized()) {
          await manager.unmaximize();
        } else {
          await manager.maximize();
        }
      });

  static Future<bool> isMaximized() async {
    if (!isSupported) return false;
    try {
      await windowManager.ensureInitialized();
      return await windowManager.isMaximized();
    } catch (_) {
      return false;
    }
  }

  static Future<void> _run(Future<void> Function(WindowManager manager) action) async {
    if (!isSupported) return;
    await bind();
    try {
      await action(windowManager);
    } catch (error) {
      debugPrint('[window] command failed: $error');
    }
  }
}
