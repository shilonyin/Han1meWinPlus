import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'src/core/frame_monitor.dart';
import 'src/features/comics/comic_source_manager.dart';
import 'src/app.dart';
import 'src/core/app_logger.dart';
import 'src/core/app_notifications.dart';
import 'src/core/deep_link.dart';
import 'src/core/developer_mode.dart';
import 'src/core/face/face_focus_service.dart';
import 'src/core/scroll_activity.dart';
import 'src/core/scroll_probe.dart';
import 'src/core/media_player_initializer.dart';
import 'src/core/media_temp_directory.dart';
import 'src/core/playback_speed_policy.dart';
import 'src/core/settings.dart';
import 'src/core/shader_service.dart';
import 'src/core/window_chrome.dart';
import 'src/data/local/json_store.dart';
import 'src/data/local/update_installer.dart';
import 'src/data/remote/han1me_http_client.dart';
import 'src/data/remote/webview_environment.dart';
import 'src/features/settings/settings_controller.dart';
import 'src/features/video/play_window.dart';
import 'src/features/video/play_window_app.dart';

Future<void> main(List<String> args) async {
  // 第一件事就落一条诊断：这条必须**同步、无条件**写出来，且不看任何设置。
  // 之前把日志放在后面（读完设置之后），一旦真正的故障发生在更早的位置，
  // 日志里就什么都看不到 —— 排查时会误以为是「代码没跑」。
  unawaited(writeStartupMarker(args));
  // 版本号要在第一条日志之前拿到，否则「=== 应用启动 v? ===」那行没有版本，
  // 而用户报问题时第一件要确认的就是「你装的是哪一版」。
  try {
    final info = await PackageInfo.fromPlatform();
    appLoggerVersionLabel = '${info.version}+${info.buildNumber}';
  } catch (_) {
    // 读不到就用占位符，日志本身不该因此中断。
  }
  // 常驻日志：接上之后 `debugPrint` 也会落盘，出问题时从设置页导出即可，
  // 不必再临时埋诊断、重编译、请用户复现一轮（见 app_logger.dart 的说明）。
  await initAppLogger();
  AppLogger.instance.info('启动参数: ${args.join(' ')}', tag: 'startup');
  // mpv（media_kit）打开片源时要往 `Directory.systemTemp` 写一个临时播放列表，
  // `%TEMP%` 不可写时这里会直接抛异常、播放页永远转圈。把整个应用跑在「临时目录
  // 一定可写」的 zone 里，两种情况都能正常开播（见 media_temp_directory.dart）。
  await runWithWritableMediaTemp(() => _run(args));
}

Future<void> _run(List<String> args) async {
  final startupWatch = Stopwatch()..start();
  WidgetsFlutterBinding.ensureInitialized();
  // 独立播放窗口（多进程多窗口）：`--play-window --video=<id>` 启动的进程只渲染
  // 播放页，不进主应用的启动流程（托盘 / 热键 / 更新检查都不参与）。
  // 注意这不是 desktop_multi_window 的多引擎方案——那套与手写 runner 不兼容
  //（副窗口一创建主窗口引擎就假死，见 windows/runner/main.cpp 的 NOTE）；
  // 这里每个播放窗口是独立进程，各有各的引擎与消息循环，互不影响。
  final playWindow = PlayWindowArgs.fromArguments(args);
  if (playWindow != null) {
    await _runPlayWindow(playWindow);
    return;
  }
  // `han1me://` scheme 唤起时系统把链接放进命令行参数（runner 已转交 Dart）。
  final initialLink = DeepLink.fromArguments(args);
  // 开发用 `--preview=/settings/theme`：启动后直接落到该页面，方便逐页截图比对
  // 设计稿（否则每改一次样式都要手动点过去一遍）。没有这个参数时为 null，
  // 生产行为完全不受影响。
  final previewRoute = DeepLink.previewFromArguments(args);
  // 列表页图片数量多（首页 + 搜索 + 库 + 预告），默认的 100MB / 1000 张容易被挤掉，
  // 被淘汰的图再滚回来就要重新解码甚至重新下载。桌面端内存宽裕，放宽一倍以上。
  PaintingBinding.instance.imageCache.maximumSizeBytes = 300 << 20;
  PaintingBinding.instance.imageCache.maximumSize = 2000;
  final loadedSettings = await SettingsStore(JsonStore()).load();
  // WebView2 的域名解析覆盖/代理参数要在**任何 WebView2 创建之前**写进进程环境，
  // 所以放在这里（设置刚读完、还没有任何 WebView）。见 `bootstrapWebViewArguments`：
  // 它同时负责把 WebView2 环境创建失败的原因落进 webview_diagnostics.log ——
  // 本应用是 GUI 子系统程序，从终端启动读不到 debugPrint 输出。
  await bootstrapWebViewArguments(loadedSettings);
  // Toast 通知要在 runApp 之前初始化（Windows 侧要建开始菜单快捷方式）。
  AppNotifications.enabled = loadedSettings.notificationsEnabled;
  await AppNotifications.ensureInitialized();
  // The runner shows the window before the engine is up, so the title bar style
  // has to be applied from here. Doing it before runApp keeps the change on the
  // splash screen instead of on the first painted frame.
  debugPrint('[startup] system title bar: ${loadedSettings.useSystemTitleBar}');
  await WindowChrome.setUseSystemTitleBar(loadedSettings.useSystemTitleBar);
  // 窗口此时已是默认尺寸（大于下限），这一步只登记下限，不会改动窗口。
  await WindowChrome.applyMinimumSize();
  debugPrint(
    '[startup] engine+settings: ${startupWatch.elapsedMilliseconds}ms',
  );
  await PlaybackSpeedPolicy.initialize();
  final settings =
      PlaybackSpeedPolicy.isHarmonyOs &&
          loadedSettings.playerEngine != PlayerEngine.libMpv
      ? loadedSettings.copyWith(playerEngine: PlayerEngine.libMpv)
      : loadedSettings;
  if (!identical(settings, loadedSettings)) {
    await SettingsStore(JsonStore()).save(settings);
  }
  // 在首帧发出任何图片或接口请求前安装全局网络覆写与 CDN 改写，避免图片缓存器锁死裸 HttpClient。
  await _applyNetworkSettings(settings);
  // mpv 的 libmpv-2.dll 会在 MediaKit.ensureInitialized() 里被同步 LoadLibrary 加载，
  // 冷启动（磁盘读取 + 杀软扫描）可能耗数百毫秒。首屏 ExplorePage 用不到播放器，
  // 所以把播放器初始化整体挪到首帧之后再执行，缩短启动图停留时间。
  // 真正打开视频时才创建 Player()，那时 DLL 早已加载完毕，不存在竞态。
  WidgetsBinding.instance.addPostFrameCallback((_) {
    debugPrint(
      '[startup] first-frame done: ${startupWatch.elapsedMilliseconds}ms',
    );
    MediaPlayerInitializer.bootstrap(settings);
    unawaited(ComicSourceManager.instance.warmDirectory().catchError((Object error) {
      debugPrint('[reading] source directory: $error');
    }));
  });
  // 性能诊断：掉帧时把帧耗时写进日志（tag=perf），正常帧不记。
  FrameMonitor.attach();
  runApp(
    ProviderScope(
      overrides: [
        settingsProvider.overrideWith(() => SettingsController(settings)),
      ],
      child: NotificationListener<ScrollNotification>(
        // 有任何滚动就把人脸检测挂起，停手 400ms 后再继续：
        // 检测跑在 isolate 里，但和界面抢 CPU 与磁盘，滚动时会拉高帧耗时。
        onNotification: (notification) {
          ScrollActivityTracker.note();
          FaceFocusService.instance.noteScrollActivity();
          ScrollProbe.handle(notification);
          return false;
        },
        child: Han1meApp(initialLink: initialLink, previewRoute: previewRoute),
      ),
    ),
  );
  unawaited(_postLaunch());
}

Future<void> _postLaunch() async {
  try {
    await Future.wait([
      ShaderService.copyToStorage(),
      UpdateInstaller(Dio()).removeStaleUpdate(),
    ]);
  } catch (_) {}
}

/// 独立播放窗口的启动流程：只加载设置（主题 / 播放器参数跟主窗口共用同一份
/// setting.json）、应用标题栏偏好、首帧后初始化播放内核，然后跑精简的
/// [PlayWindowApp]。通知、深链、更新清理这些主窗口专属的启动步骤全部跳过。
Future<void> _runPlayWindow(PlayWindowArgs args) async {
  // 界面层据此避开「只有主窗口才能做的事」（下载调度器只有一个进程能持有）。
  isPlayWindowProcess = true;
  // 播放窗口是**独立进程**，它跟主窗口共写同一份日志文件。多条线索（多进程写文件
  // 撞车、播放器起不来）只有在对得上两个进程各自的记录时才查得动，所以这里也记。
  AppLogger.instance.info('播放窗口启动 video=${args.videoId}', tag: 'play-window');
  final settings = await SettingsStore(JsonStore()).load();
  // 播放窗口不挂 AppStartupEffects，全局标志与网络覆写都在这里单独同步一次。
  developerMode.value = settings.developerMode;
  await _applyNetworkSettings(settings);
  await WindowChrome.setUseSystemTitleBar(settings.useSystemTitleBar);
  await WindowChrome.applyMinimumSize();
  WidgetsBinding.instance.addPostFrameCallback(
    (_) => MediaPlayerInitializer.bootstrap(settings),
  );
  runApp(
    ProviderScope(
      overrides: [
        settingsProvider.overrideWith(() => SettingsController(settings)),
      ],
      child: PlayWindowApp(videoId: args.videoId),
    ),
  );
}

Future<void> _applyNetworkSettings(AppSettings settings) =>
    Han1meHttpClient().setNetworkSettings(
      useBuiltInHosts: settings.useBuiltInHosts,
      useDoh: settings.useDoh,
      dohPreset: settings.dohPreset,
      dohCustomUrl: settings.dohCustomUrl,
      dohBootstrapIps: settings.dohBootstrapIps,
      dohTimeoutSeconds: settings.dohTimeoutSeconds,
      proxyMode: settings.proxyMode,
      customProxy: settings.customProxy,
      useAddressRanking: settings.useAddressRanking,
      customHosts: settings.customHosts,
      useEch: settings.useEch,
    );
