import 'dart:io';

import 'package:flutter/material.dart';

import '../data/local/json_store.dart';
import 'platform_paths.dart';
import 'player_hotkey_registry.dart';
import 'video_decoders.dart';

enum AppThemeMode { system, light, dark }

enum AppThemeColor {
  rose,
  blue,
  teal,
  amber,
  green,
  orange,
  indigo,
  pink,
  purple,
  white,
  custom,
}

enum AppLanguage { system, simplifiedChinese, traditionalChinese, english }

enum PlayerEngine { exoPlayer, avPlayer, libMpv }

enum VideoRenderer { auto, gpu, gpuNext, mediacodecEmbed }

enum VideoView { platformView, surfaceView }

/// 超分辨率方案。`efficiency` / `quality` 是 Anime4K 的两个档位。
/// 序列化按枚举名保存，所以已有的值不能改名或删除，新方案只能往后追加。
///
/// 注：曾评估过 ArtCNN（与 Anime4K 同类的模型放大），但它是纯计算着色器实现，
/// 而本应用默认的 libmpv 渲染链路走 ANGLE（OpenGL ES 3.0，`compute shaders=0`），
/// 计算着色器 pass 会被直接丢弃，实测编译失败，因此未收录。
enum SuperResolutionMode { off, efficiency, quality, natural }

enum VideoAspectRatio { auto, crop, stretch, ratio4x3 }

/// 画面调节预设。序列化按枚举名保存，新值只能往后追加。
enum VideoColorPreset { standard, vivid, soft, bright, cinema, custom }

/// libmpv 的 `gpu-api`：`auto` 由 mpv 自选（Windows 上通常落到 ANGLE / OpenGL ES），
/// `vulkan` / `d3d11` 走原生后端——**只有这两条链路支持 compute shader**，
/// ArtCNN 这类纯计算着色器的超分辨率模型才可能跑起来。
///
/// 序列化按枚举名保存，新值只能往后追加。
enum MpvGpuApi { auto, vulkan, d3d11 }

/// 窗口背景材质：`none` 保持纯色（现状），`mica` 走 Win11 Mica，`acrylic` 走 Win10 的亚克力。
/// 序列化按枚举名保存，新值只能往后追加。
enum WindowBackdrop { none, mica, acrylic }

/// 「我的」页面顶部横幅的背景来源：`recentWatch` 自动取最近观看记录的封面，
/// `customImage` 显示本地选择的静态图片或动图，`gradient` 使用随主题色联动的默认渐变。
/// 序列化按枚举名保存，新值只能往后追加。
enum ProfileBannerMode { recentWatch, customImage, gradient }

extension PlayerEngineX on PlayerEngine {
  static List<PlayerEngine> get available {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      return const [PlayerEngine.libMpv];
    }
    if (Platform.isIOS) {
      return const [PlayerEngine.avPlayer, PlayerEngine.libMpv];
    }
    if (Platform.isAndroid) {
      return const [PlayerEngine.exoPlayer, PlayerEngine.libMpv];
    }
    return const [PlayerEngine.libMpv];
  }

  static PlayerEngine get defaultEngine => PlayerEngine.libMpv;
}

extension VideoRendererX on VideoRenderer {
  String? get mpvValue => switch (this) {
    VideoRenderer.auto => null,
    VideoRenderer.gpu => 'gpu',
    VideoRenderer.gpuNext => 'gpu-next',
    VideoRenderer.mediacodecEmbed => 'mediacodec_embed',
  };
}

const defaultDownloadPath = '';

class AppSettings {
  const AppSettings({
    this.themeMode = AppThemeMode.dark,
    this.baseUrl = 'https://hanime1.com',
    this.preferredQuality = 720,
    this.resumePlayback = true,
    this.autoPlayOnOpen = true,
    this.keyframesEnabled = true,
    this.language = AppLanguage.system,
    this.playerEngine = PlayerEngine.libMpv,
    this.hardwareAcceleration = true,
    this.hardwareDecoder = defaultHardwareDecoder,
    this.videoRenderer = VideoRenderer.auto,
    this.videoView = VideoView.platformView,
    this.customParameters = const [],
    this.superResolutionMode = SuperResolutionMode.off,
    this.autoUpdate = true,
    this.useUpdateMirror = true,
    this.themeColor = AppThemeColor.white,
    this.customThemeColor = '62539F',
    this.useMonetColors = false,
    this.amoledMode = false,
    this.textScale = 1,
    this.downloadSpeedLimitMbps = 0,
    this.concurrentDownloads = 2,
    this.autoGroupDownloads = true,
    this.groupNameFromSeries = false,
    this.groupNameTraditional = false,
    this.downloadPath = defaultDownloadPath,
    this.comicDownloadPath = '',
    this.defaultPlaybackSpeed = 1,
    this.playbackVolume = 1,
    this.dialogueEnhance = false,
    this.longPressPlaybackSpeed = 2,
    this.playerControlsTimeoutSeconds = 4,
    this.seekSensitivity = .35,
    this.appLockEnabled = false,
    this.emergencyExitEnabled = false,
    this.hideFromRecents = false,
    this.commentsEnabled = true,
    this.blockedCommentKeywords = const [],
    this.comicMode = false,
    this.previewSource = 'auto',
    this.videoBaseUrl = 'https://hanime1.com',
    this.useBuiltInHosts = false,
    this.customHosts = '',
    this.useEch = true,
    this.useCustomMirrorSite = false,
    this.customMirrorSite = '',
    this.customMirrorSites = const [],
    this.appendCustomMirrorPath = true,
    this.useAddressRanking = true,
    this.useDoh = false,
    this.dohPreset = 'alidns',
    this.dohCustomUrl = '',
    this.dohBootstrapIps = '',
    this.dohTimeoutSeconds = 10,
    this.proxyMode = 'direct',
    this.customProxy = '',
    this.useCompactSearchCards = true,
    this.expandHomeVideoCards = false,
    this.useSystemTitleBar = false,
    this.minimizeToTray = false,
    this.globalHotkeysEnabled = true,
    this.hotkeyBindings = const {},
    this.hotkeyDefaultsMigrated = false,
    this.proxyDefaultsMigrated = false,
    this.windowBackdrop = WindowBackdrop.none,
    this.profileBannerMode = ProfileBannerMode.recentWatch,
    this.profileBannerPath = '',
    this.notificationsEnabled = true,
    this.gpuApi = MpvGpuApi.auto,
    this.localMediaDirectory = '',
    this.dlnaReceiverEnabled = false,
    this.homeQuickCategories = const <String>[],
    this.homeQuickCategoriesCustomized = false,
    this.blockedVideoTitleKeywords = const [],
    this.blockedAuthors = const [],
    this.blockedVideoTags = const [],
    this.minimumVideoDurationSeconds = 0,
    this.minimumVideoViews = 0,
    this.exemptSubscribedAuthors = true,
    this.applyRecommendationFiltersToRelated = true,
    this.applyRecommendationFiltersToSearch = true,
    this.blockedCommentUsers = const [],
    this.incognitoPlayback = false,
    this.autoPlayNext = false,
    this.loopPlayback = false,
    this.autoPictureInPicture = false,
    this.videoAspectRatio = VideoAspectRatio.auto,
    this.videoRotation = 0,
    this.videoColorPreset = VideoColorPreset.standard,
    this.videoBrightness = 0,
    this.videoContrast = 0,
    this.videoSaturation = 0,
    this.videoGamma = 0,
    this.skipSeconds = 80,
    this.webDavEnabled = false,
    this.webDavHistorySync = false,
    this.webDavFavoriteSync = false,
    this.webDavComicSync = true,
    this.webDavAutoSync = false,
    this.lastWebDavSyncAt,
    this.webDavUrl = '',
    this.webDavUsername = '',
    this.webDavPassword = '',
    this.developerMode = false,
  });

  final AppThemeMode themeMode;
  final String baseUrl;
  final int preferredQuality;
  final bool resumePlayback;
  final bool autoPlayOnOpen;
  final bool keyframesEnabled;
  final AppLanguage language;
  final PlayerEngine playerEngine;
  final bool hardwareAcceleration;

  /// 传给 mpv 的 hwdec 值（仅在硬件解码开启时生效）
  final String hardwareDecoder;
  final VideoRenderer videoRenderer;
  final VideoView videoView;
  final List<String> customParameters;
  final SuperResolutionMode superResolutionMode;
  final bool autoUpdate;
  final bool useUpdateMirror;
  final AppThemeColor themeColor;
  final String customThemeColor;
  final bool useMonetColors;
  final bool amoledMode;
  final double textScale;
  final double downloadSpeedLimitMbps;
  final int concurrentDownloads;
  final bool autoGroupDownloads;
  final bool groupNameFromSeries;
  final bool groupNameTraditional;
  final String downloadPath;

  /// 漫画章节的落盘根目录；空串表示默认落点（应用支持目录/comic_downloads）。
  /// 与视频的 [downloadPath] 分开：两侧文件结构不同，混在一个目录里扫盘会互相干扰。
  final String comicDownloadPath;
  final double defaultPlaybackSpeed;

  /// 播放器音量（0–1）。每次新建播放器时恢复这个值，否则每次都回到满音量
  /// （`VideoPlayerController` 的默认值就是 1.0，没人管的话每次都满）。
  final double playbackVolume;

  /// 对白增强：用 speechnorm + dynaudnorm 做语音与动态归一化，
  /// 平衡响亮的音效和轻声的对白（夜间模式）。
  final bool dialogueEnhance;
  final double longPressPlaybackSpeed;
  final int playerControlsTimeoutSeconds;
  final double seekSensitivity;
  final bool appLockEnabled;
  final bool emergencyExitEnabled;
  final bool hideFromRecents;
  final bool commentsEnabled;
  final List<String> blockedCommentKeywords;
  final bool comicMode;

  /// 新番预告的数据源：`auto`（默认站点不可用时自动改用 Getchu）、`default`（只用默认站点）、`getchu`。
  final String previewSource;
  final String videoBaseUrl;
  final bool useBuiltInHosts;

  /// 用户自定义的直连优选 IP 列表（逗号分隔），非空且有效时优先于内置列表。
  final String customHosts;

  /// 是否启用 Windows 原生 TLS 1.3 ECH（Encrypted Client Hello）直连。
  final bool useEch;
  final bool useCustomMirrorSite;

  /// 当前生效的自定义镜像（[customMirrorSites] 里被选中的那一个）。
  final String customMirrorSite;

  /// 备用的自定义镜像候选。镜像站随时会挂，只存一个的话每次换站都要重新手输；
  /// 存一份候选列表就能在设置里直接切换、在诊断页逐条测速。
  final List<String> customMirrorSites;
  final bool appendCustomMirrorPath;

  /// 是否按实测延迟自动优选内置候选地址（见 `AddressRanker`）。关闭则回到列表原顺序（IPv4 优先）。
  final bool useAddressRanking;
  final bool useDoh;
  final String dohPreset;
  final String dohCustomUrl;
  final String dohBootstrapIps;
  final int dohTimeoutSeconds;

  /// 代理模式：`system` 跟随系统代理（默认）、`direct` 不使用代理、`custom` 用 [customProxy]。
  ///
  /// 注意：只要走代理，连接工厂就会把请求交给代理，内置 Hosts 与 DoH 都会被绕过；
  /// `direct` 才能用上内置地址（实测内置 IP 直连站点比走代理还快）。
  final String proxyMode;
  final String customProxy;
  final bool useCompactSearchCards;
  final bool expandHomeVideoCards;
  final bool useSystemTitleBar;

  /// 关闭按钮收进系统托盘而不是退出（托盘菜单负责「显示窗口 / 退出」）。
  final bool minimizeToTray;

  /// 注册系统级热键（窗口未激活时也生效）。默认开启；全局键位统一带 Ctrl+Alt
  /// 修饰，与其它软件的裸键冲突率很低。老配置里的 false 是旧版写死的默认值，
  /// 由 [hotkeyDefaultsMigrated] 一次性迁移回 true，之后尊重用户选择。
  final bool globalHotkeysEnabled;

  /// 快捷键的用户绑定（动作 id → 组合键字符串，见 `PlayerHotkeyRegistry`）。
  /// 只存被改过的动作；空表 = 全部默认键位。应用内快捷键不受
  /// [globalHotkeysEnabled] 开关控制（那是全局热键的总闸）。
  final Map<String, String> hotkeyBindings;

  /// 快捷键默认开启的一次性迁移标记。老版本的 [toJson] 把当时的默认值
  /// `globalHotkeysEnabled: false` 全量写进了 setting.json，无法与「用户主动
  /// 关闭」区分：没有此标记的配置在载入时会被强制置回 true；迁移后用户再
  /// 关掉就是真关（标记随下一次设置保存落盘，不会再被迁移打扰）。
  final bool hotkeyDefaultsMigrated;

  /// 代理模式默认值的一次性迁移标记，与 [hotkeyDefaultsMigrated] 同一套路。
  ///
  /// 旧版代理默认是「跟随系统」，而 [toJson] 全量落盘，于是每个老配置里都存着
  /// 那个 'system'，与「用户主动选的跟随系统」无法区分。默认跟随系统会让没配代理
  /// 的机器也走一遍系统代理设置，出问题时很难判断是站点不可达还是代理链路的问题；
  /// 所以没有此标记的配置在载入时把 'system' 改回 'direct'（'custom' 不动），
  /// 迁移后用户再选跟随系统就是真选。
  final bool proxyDefaultsMigrated;

  /// 窗口背景材质。默认 `none` 保持纯色，开启后由 [appTheme] 把表面调成半透明让材质透出来。
  final WindowBackdrop windowBackdrop;

  /// 「我的」页面顶部横幅背景来源，默认自动联动最近观看记录的封面。
  final ProfileBannerMode profileBannerMode;

  /// 「我的」页面自定义本地横幅图片或动图的持久化路径（空串表示未选择）。
  final String profileBannerPath;

  /// 桌面通知（下载完成 / 更新可用）。默认开，可以整体关掉。
  final bool notificationsEnabled;

  /// libmpv 渲染后端。切到 Vulkan / D3D11 才能用上 compute shader（为 ArtCNN 铺路）。
  final MpvGpuApi gpuApi;

  /// 本地媒体库目录：非空时扫描其中的视频并监听增删（见 `LocalMediaRepository`）。
  final String localMediaDirectory;

  /// DLNA 接收端（PC 作投屏目标）：开启后在局域网里广播一个 MediaRenderer。
  /// 默认关——它会常驻监听 1900 端口并起一个本地 HTTP 服务。
  final bool dlnaReceiverEnabled;

  /// 顶栏「快捷分类」：存的是**站点原始分类名**（如「最新上市」），与界面语言无关，
  /// 显示时再本地化。未自定义时首页用设计稿的默认页签。
  final List<String> homeQuickCategories;

  /// 用户是否在设置页改过快捷分类。单独记这个标记：清空列表也是明确的自定义，
  /// 不能再当成「没设置过」回弹到默认页签。
  final bool homeQuickCategoriesCustomized;
  final List<String> blockedVideoTitleKeywords;
  final List<String> blockedAuthors;
  final List<String> blockedVideoTags;
  final int minimumVideoDurationSeconds;
  final int minimumVideoViews;
  final bool exemptSubscribedAuthors;
  final bool applyRecommendationFiltersToRelated;
  final bool applyRecommendationFiltersToSearch;
  final List<String> blockedCommentUsers;
  final bool incognitoPlayback;
  final bool autoPlayNext;
  final bool loopPlayback;
  final bool autoPictureInPicture;
  final VideoAspectRatio videoAspectRatio;

  /// 画面旋转角度，只允许 0 / 90 / 180 / 270。
  ///
  /// 竖屏拍摄的片子横过来看时两侧会有大片黑边，转 90° 才能铺满；
  /// 它与 [videoAspectRatio]（适应 / 裁剪 / 拉伸）是**正交**的两件事，
  /// 所以单独一个设置，不塞进那个枚举。
  final int videoRotation;

  /// 画面调节预设（手动拖动滑杆后变为 custom）。
  final VideoColorPreset videoColorPreset;

  /// mpv 画面均衡器，范围 -100..100，0 表示不改变画面。
  final double videoBrightness;
  final double videoContrast;
  final double videoSaturation;
  final double videoGamma;
  final int skipSeconds;
  final bool webDavEnabled;
  final bool webDavHistorySync;
  final bool webDavFavoriteSync;
  final bool webDavComicSync;
  final bool webDavAutoSync;

  /// 最近一次 WebDAV 同步成功的时间戳（毫秒），未同步过为 null。
  final int? lastWebDavSyncAt;
  final String webDavUrl;
  final String webDavUsername;
  final String webDavPassword;

  /// 开发者模式：开启后所有视频封面用纯色占位代替。
  /// 点视频只加载播放窗口而不真正解码播放。
  /// 用于排查界面 / 窗口逻辑时不触发网络与解码器。
  /// 默认关，属于临时调试开关，不参与任何同步或备份。
  final bool developerMode;

  ThemeMode get materialThemeMode => switch (themeMode) {
    AppThemeMode.system => ThemeMode.system,
    AppThemeMode.light => ThemeMode.light,
    AppThemeMode.dark => ThemeMode.dark,
  };

  /// 实际生效的明暗：`system` 跟系统走，其余按用户选择。
  ///
  /// 窗口材质（Mica / Acrylic）要用它，而不是直接读 `Theme.of(context)`：
  /// provider 的回调先于 widget 重建触发，那时 `Theme.of` 还是切换前的旧亮度，
  /// 从深色切到浅色就会把材质留在深色上。这里是纯推导，跟重建时序无关。
  Brightness effectiveBrightness(Brightness platformBrightness) =>
      switch (themeMode) {
        AppThemeMode.system => platformBrightness,
        AppThemeMode.light => Brightness.light,
        AppThemeMode.dark => Brightness.dark,
      };

  /// AMOLED（表面纯黑）**只作用于深色主题**：`appTheme` 里这个开关只传给
  /// darkTheme，浅色主题下它不该改变任何颜色。
  ///
  /// 拿裸的 [amoledMode] 去改颜色就会在浅色主题下出错——侧栏曾据此把底色换成
  /// 4% 白，开着窗口材质时几乎全透明、直接透出材质，看着就是「侧栏发灰、
  /// 和内容区不是一套」。所以判断要带上实际生效的 [brightness]。
  bool amoledApplies(Brightness brightness) =>
      amoledMode && brightness == Brightness.dark;

  bool get mirrorActive => useCustomMirrorSite && customMirrorSite.isNotEmpty;

  String get homeBaseUrl => mirrorActive ? customMirrorSite : baseUrl;

  String get resolvedBaseUrl {
    if (!mirrorActive) return baseUrl;
    return appendCustomMirrorPath
        ? customMirrorSite
        : _rootUrl(customMirrorSite);
  }

  static String _rootUrl(String url) {
    final uri = Uri.parse(url);
    return '${uri.scheme}://${uri.authority}';
  }

  Map<String, dynamic> toJson() => {
    'themeMode': themeMode.name,
    'baseUrl': baseUrl,
    'preferredQuality': preferredQuality,
    'resumePlayback': resumePlayback,
    'autoPlayOnOpen': autoPlayOnOpen,
    'keyframesEnabled': keyframesEnabled,
    'language': language.name,
    'playerEngine': playerEngine.name,
    'hardwareAcceleration': hardwareAcceleration,
    'hardwareDecoder': hardwareDecoder,
    'videoRenderer': videoRenderer.name,
    'videoView': videoView.name,
    'customParameters': customParameters,
    'superResolutionMode': superResolutionMode.name,
    'autoUpdate': autoUpdate,
    'useUpdateMirror': useUpdateMirror,
    'themeColor': themeColor.name,
    'customThemeColor': customThemeColor,
    'useMonetColors': useMonetColors,
    'amoledMode': amoledMode,
    'textScale': textScale,
    'downloadSpeedLimitMbps': downloadSpeedLimitMbps,
    'concurrentDownloads': concurrentDownloads,
    'autoGroupDownloads': autoGroupDownloads,
    'groupNameFromSeries': groupNameFromSeries,
    'groupNameTraditional': groupNameTraditional,
    'downloadPath': downloadPath,
    'comicDownloadPath': comicDownloadPath,
    'defaultPlaybackSpeed': defaultPlaybackSpeed,
    'playbackVolume': playbackVolume,
    'dialogueEnhance': dialogueEnhance,
    'longPressPlaybackSpeed': longPressPlaybackSpeed,
    'playerControlsTimeoutSeconds': playerControlsTimeoutSeconds,
    'seekSensitivity': seekSensitivity,
    'appLockEnabled': appLockEnabled,
    'emergencyExitEnabled': emergencyExitEnabled,
    'hideFromRecents': hideFromRecents,
    'commentsEnabled': commentsEnabled,
    'blockedCommentKeywords': blockedCommentKeywords,
    'comicMode': comicMode,
    'previewSource': previewSource,
    'videoBaseUrl': videoBaseUrl,
    'useBuiltInHosts': useBuiltInHosts,
    'customHosts': customHosts,
    'useEch': useEch,
    'useCustomMirrorSite': useCustomMirrorSite,
    'customMirrorSite': customMirrorSite,
    'customMirrorSites': customMirrorSites,
    'appendCustomMirrorPath': appendCustomMirrorPath,
    'useAddressRanking': useAddressRanking,
    'useDoh': useDoh,
    'dohPreset': dohPreset,
    'dohCustomUrl': dohCustomUrl,
    'dohBootstrapIps': dohBootstrapIps,
    'dohTimeoutSeconds': dohTimeoutSeconds,
    'proxyMode': proxyMode,
    'customProxy': customProxy,
    'useCompactSearchCards': useCompactSearchCards,
    'expandHomeVideoCards': expandHomeVideoCards,
    'useSystemTitleBar': useSystemTitleBar,
    'minimizeToTray': minimizeToTray,
    'globalHotkeysEnabled': globalHotkeysEnabled,
    'hotkeyBindings': hotkeyBindings,
    'hotkeyDefaultsMigrated': hotkeyDefaultsMigrated,
    'proxyDefaultsMigrated': proxyDefaultsMigrated,
    'windowBackdrop': windowBackdrop.name,
    'profileBannerMode': profileBannerMode.name,
    'profileBannerPath': profileBannerPath,
    'notificationsEnabled': notificationsEnabled,
    'gpuApi': gpuApi.name,
    'localMediaDirectory': localMediaDirectory,
    'dlnaReceiverEnabled': dlnaReceiverEnabled,
    'homeQuickCategories': homeQuickCategories,
    'homeQuickCategoriesCustomized': homeQuickCategoriesCustomized,
    'blockedVideoTitleKeywords': blockedVideoTitleKeywords,
    'blockedAuthors': blockedAuthors,
    'blockedVideoTags': blockedVideoTags,
    'minimumVideoDurationSeconds': minimumVideoDurationSeconds,
    'minimumVideoViews': minimumVideoViews,
    'exemptSubscribedAuthors': exemptSubscribedAuthors,
    'applyRecommendationFiltersToRelated': applyRecommendationFiltersToRelated,
    'applyRecommendationFiltersToSearch': applyRecommendationFiltersToSearch,
    'blockedCommentUsers': blockedCommentUsers,
    'incognitoPlayback': incognitoPlayback,
    'autoPlayNext': autoPlayNext,
    'loopPlayback': loopPlayback,
    'autoPictureInPicture': autoPictureInPicture,
    'videoAspectRatio': videoAspectRatio.name,
    'videoRotation': videoRotation,
    'videoColorPreset': videoColorPreset.name,
    'videoBrightness': videoBrightness,
    'videoContrast': videoContrast,
    'videoSaturation': videoSaturation,
    'videoGamma': videoGamma,
    'skipSeconds': skipSeconds,
    'webDavEnabled': webDavEnabled,
    'webDavHistorySync': webDavHistorySync,
    'webDavFavoriteSync': webDavFavoriteSync,
    'webDavComicSync': webDavComicSync,
    'webDavAutoSync': webDavAutoSync,
    if (lastWebDavSyncAt != null) 'lastWebDavSyncAt': lastWebDavSyncAt,
    'webDavUrl': webDavUrl,
    'webDavUsername': webDavUsername,
    'webDavPassword': webDavPassword,
    'developerMode': developerMode,
  };

  factory AppSettings.fromJson(Map<String, dynamic> json) => AppSettings(
    themeMode: _themeMode(json['themeMode'] as String?),
    baseUrl: json['baseUrl'] as String? ?? 'https://hanime1.com',
    preferredQuality: json['preferredQuality'] as int? ?? 720,
    resumePlayback: json['resumePlayback'] as bool? ?? true,
    autoPlayOnOpen: json['autoPlayOnOpen'] as bool? ?? true,
    keyframesEnabled: json['keyframesEnabled'] as bool? ?? true,
    language: _language(json['language'] as String?),
    playerEngine: _playerEngine(json['playerEngine'] as String?),
    hardwareAcceleration: json['hardwareAcceleration'] as bool? ?? true,
    hardwareDecoder: knownHardwareDecoder(json['hardwareDecoder'] as String?),
    videoRenderer:
        _enumByName(VideoRenderer.values, json['videoRenderer'] as String?) ??
        VideoRenderer.auto,
    videoView:
        _enumByName(VideoView.values, json['videoView'] as String?) ??
        VideoView.platformView,
    customParameters: (json['customParameters'] as List? ?? const [])
        .whereType<String>()
        .toList(),
    superResolutionMode:
        _enumByName(
          SuperResolutionMode.values,
          json['superResolutionMode'] as String?,
        ) ??
        SuperResolutionMode.off,
    autoUpdate: json['autoUpdate'] as bool? ?? true,
    useUpdateMirror: json['useUpdateMirror'] as bool? ?? true,
    themeColor: _themeColor(json['themeColor'] as String?),
    customThemeColor: _hexColor(json['customThemeColor'] as String?),
    useMonetColors: json['useMonetColors'] as bool? ?? false,
    amoledMode: json['amoledMode'] as bool? ?? false,
    textScale: ((json['textScale'] as num?)?.toDouble() ?? 1)
        .clamp(.8, 1.4)
        .toDouble(),
    downloadSpeedLimitMbps:
        (json['downloadSpeedLimitMbps'] as num?)?.toDouble() ?? 0,
    concurrentDownloads: (json['concurrentDownloads'] as int? ?? 2).clamp(1, 5),
    autoGroupDownloads: json['autoGroupDownloads'] as bool? ?? true,
    groupNameFromSeries: json['groupNameFromSeries'] as bool? ?? false,
    groupNameTraditional: json['groupNameTraditional'] as bool? ?? false,
    downloadPath: json['downloadPath'] as String? ?? defaultDownloadPath,
    comicDownloadPath: json['comicDownloadPath'] as String? ?? '',
    defaultPlaybackSpeed:
        ((json['defaultPlaybackSpeed'] as num?)?.toDouble() ?? 1)
            .clamp(.25, 3)
            .toDouble(),
    playbackVolume: ((json['playbackVolume'] as num?)?.toDouble() ?? 1)
        .clamp(0, 1)
        .toDouble(),
    dialogueEnhance: json['dialogueEnhance'] as bool? ?? false,
    longPressPlaybackSpeed:
        ((json['longPressPlaybackSpeed'] as num?)?.toDouble() ?? 2)
            .clamp(1, 3)
            .toDouble(),
    playerControlsTimeoutSeconds:
        (json['playerControlsTimeoutSeconds'] as int? ?? 4).clamp(1, 15),
    seekSensitivity: ((json['seekSensitivity'] as num?)?.toDouble() ?? .35)
        .clamp(.1, 1)
        .toDouble(),
    appLockEnabled: json['appLockEnabled'] as bool? ?? false,
    emergencyExitEnabled: json['emergencyExitEnabled'] as bool? ?? false,
    hideFromRecents: json['hideFromRecents'] as bool? ?? false,
    commentsEnabled: json['commentsEnabled'] as bool? ?? true,
    blockedCommentKeywords:
        (json['blockedCommentKeywords'] as List? ?? const [])
            .whereType<String>()
            .toList(),
    comicMode: json['comicMode'] as bool? ?? false,
    previewSource: _previewSource(json['previewSource'] as String?),
    videoBaseUrl:
        json['videoBaseUrl'] as String? ??
        (json['baseUrl'] == 'https://hanimeone.me'
            ? 'https://hanime1.com'
            : json['baseUrl'] as String? ?? 'https://hanime1.com'),
    useBuiltInHosts:
        json['useBuiltInHosts'] as bool? ??
        Platform.isWindows || Platform.isLinux || Platform.isMacOS,
    customHosts: (json['customHosts'] as String? ?? '').trim(),
    useEch: json['useEch'] as bool? ?? true,
    useCustomMirrorSite: json['useCustomMirrorSite'] as bool? ?? false,
    customMirrorSite: _mirrorUrl(json['customMirrorSite'] as String?),
    customMirrorSites: _mirrorList(
      json['customMirrorSites'],
      fallback: _mirrorUrl(json['customMirrorSite'] as String?),
    ),
    appendCustomMirrorPath: json['appendCustomMirrorPath'] as bool? ?? true,
    useAddressRanking: json['useAddressRanking'] as bool? ?? true,
    useDoh: json['useDoh'] as bool? ?? false,
    dohPreset: _dohPreset(json['dohPreset'] as String?),
    dohCustomUrl: json['dohCustomUrl'] as String? ?? '',
    dohBootstrapIps: json['dohBootstrapIps'] as String? ?? '',
    dohTimeoutSeconds: (json['dohTimeoutSeconds'] as int? ?? 10).clamp(1, 60),
    // 老用户强制迁移：见 [proxyDefaultsMigrated] 的说明。没有迁移标记的配置里，
    // 'system' 无法区分「用户主动选的」与「旧默认值写进去的」，一律按后者处理；
    // 但 'custom' 明显是主动配的（要填地址），保留不动。
    proxyMode: _proxyMode(
      json['proxyMode'] as String?,
      migrateSystemToDirect: !(json['proxyDefaultsMigrated'] as bool? ?? false),
    ),
    proxyDefaultsMigrated: true,
    customProxy: (json['customProxy'] as String? ?? '').trim(),
    useCompactSearchCards: json['useCompactSearchCards'] as bool? ?? true,
    expandHomeVideoCards: json['expandHomeVideoCards'] as bool? ?? false,
    useSystemTitleBar: json['useSystemTitleBar'] as bool? ?? false,
    minimizeToTray: json['minimizeToTray'] as bool? ?? false,
    // 老用户强制迁移：见 [hotkeyDefaultsMigrated] 的说明 —— 没有迁移标记的
    // 配置一律视为「从未主动选择过」，全局热键强制回默认开启。
    globalHotkeysEnabled: (json['hotkeyDefaultsMigrated'] as bool? ?? false)
        ? (json['globalHotkeysEnabled'] as bool? ?? true)
        : true,
    hotkeyBindings: PlayerHotkeyRegistry.sanitizeStoredBindings(
      json['hotkeyBindings'] as Map?,
    ),
    hotkeyDefaultsMigrated: true,
    windowBackdrop:
        _enumByName(WindowBackdrop.values, json['windowBackdrop'] as String?) ??
        WindowBackdrop.none,
    profileBannerMode:
        _enumByName(
          ProfileBannerMode.values,
          json['profileBannerMode'] as String?,
        ) ??
        ProfileBannerMode.recentWatch,
    profileBannerPath: (json['profileBannerPath'] as String? ?? '').trim(),
    notificationsEnabled: json['notificationsEnabled'] as bool? ?? true,
    gpuApi:
        _enumByName(MpvGpuApi.values, json['gpuApi'] as String?) ??
        MpvGpuApi.auto,
    localMediaDirectory: json['localMediaDirectory'] as String? ?? '',
    dlnaReceiverEnabled: json['dlnaReceiverEnabled'] as bool? ?? false,
    homeQuickCategories: ((json['homeQuickCategories'] as List?) ?? const [])
        .whereType<String>()
        .toList(),
    // 旧配置没有这个标记：只要已经存过非空列表，就按「用户自定义过」处理，
    // 否则升级后旧设置会被当成没设置而回弹到默认页签。
    homeQuickCategoriesCustomized:
        json['homeQuickCategoriesCustomized'] as bool? ??
        (json['homeQuickCategories'] as List?)?.isNotEmpty == true,
    blockedVideoTitleKeywords:
        (json['blockedVideoTitleKeywords'] as List? ?? const [])
            .whereType<String>()
            .toList(),
    blockedAuthors: (json['blockedAuthors'] as List? ?? const [])
        .whereType<String>()
        .toList(),
    blockedVideoTags: (json['blockedVideoTags'] as List? ?? const [])
        .whereType<String>()
        .toList(),
    minimumVideoDurationSeconds:
        (json['minimumVideoDurationSeconds'] as int? ?? 0).clamp(0, 86400),
    minimumVideoViews: (json['minimumVideoViews'] as int? ?? 0).clamp(
      0,
      1000000000,
    ),
    exemptSubscribedAuthors: json['exemptSubscribedAuthors'] as bool? ?? true,
    applyRecommendationFiltersToRelated:
        json['applyRecommendationFiltersToRelated'] as bool? ?? true,
    applyRecommendationFiltersToSearch:
        json['applyRecommendationFiltersToSearch'] as bool? ?? true,
    blockedCommentUsers: (json['blockedCommentUsers'] as List? ?? const [])
        .whereType<String>()
        .toList(),
    incognitoPlayback: json['incognitoPlayback'] as bool? ?? false,
    autoPlayNext: json['autoPlayNext'] as bool? ?? false,
    loopPlayback: json['loopPlayback'] as bool? ?? false,
    autoPictureInPicture: json['autoPictureInPicture'] as bool? ?? false,
    videoAspectRatio:
        _enumByName(
          VideoAspectRatio.values,
          json['videoAspectRatio'] as String?,
        ) ??
        VideoAspectRatio.auto,
    // 只认四个直角档位：别的值（手改配置、旧版本残留）一律回到 0，
    // 免得渲染时按任意角度转出一个歪的画面。
    videoRotation: const {0, 90, 180, 270}.contains(json['videoRotation'])
        ? json['videoRotation'] as int
        : 0,
    videoColorPreset:
        _enumByName(
          VideoColorPreset.values,
          json['videoColorPreset'] as String?,
        ) ??
        VideoColorPreset.standard,
    videoBrightness: ((json['videoBrightness'] as num?)?.toDouble() ?? 0).clamp(-100, 100),
    videoContrast: ((json['videoContrast'] as num?)?.toDouble() ?? 0).clamp(-100, 100),
    videoSaturation: ((json['videoSaturation'] as num?)?.toDouble() ?? 0).clamp(-100, 100),
    videoGamma: ((json['videoGamma'] as num?)?.toDouble() ?? 0).clamp(-100, 100),
    skipSeconds: (json['skipSeconds'] as int? ?? 80).clamp(1, 3600),
    webDavEnabled: json['webDavEnabled'] as bool? ?? false,
    webDavHistorySync: json['webDavHistorySync'] as bool? ?? false,
    webDavFavoriteSync: json['webDavFavoriteSync'] as bool? ?? false,
    webDavComicSync: json['webDavComicSync'] as bool? ?? true,
    webDavAutoSync: json['webDavAutoSync'] as bool? ?? false,
    lastWebDavSyncAt: (json['lastWebDavSyncAt'] as num?)?.toInt(),
    webDavUrl: json['webDavUrl'] as String? ?? '',
    webDavUsername: json['webDavUsername'] as String? ?? '',
    webDavPassword: json['webDavPassword'] as String? ?? '',
    developerMode: json['developerMode'] as bool? ?? false,
  );

  static AppThemeMode _themeMode(String? name) {
    for (final mode in AppThemeMode.values) {
      if (mode.name == name) return mode;
    }
    // 回落的必须是 [AppSettings.themeMode] 的默认值：缺字段（全新安装时 json 就是空的）
    // 或字段非法时都走这里，如果这里回浅色，构造函数的默认值就形同虚设。
    return AppThemeMode.dark;
  }

  static AppThemeColor _themeColor(String? name) =>
      AppThemeColor.values.where((value) => value.name == name).firstOrNull ??
      AppThemeColor.white;

  static AppLanguage _language(String? name) =>
      AppLanguage.values.where((value) => value.name == name).firstOrNull ??
      AppLanguage.system;

  static PlayerEngine _playerEngine(String? name) {
    final parsed = _enumByName(PlayerEngine.values, name);
    if (parsed != null) return parsed;
    return PlayerEngineX.defaultEngine;
  }

  static T? _enumByName<T extends Enum>(List<T> values, String? name) {
    for (final value in values) {
      if (value.name == name) return value;
    }
    return null;
  }

  static String _hexColor(String? value) {
    final normalized = value?.replaceFirst('#', '').toUpperCase() ?? '';
    return RegExp(r'^[0-9A-F]{6}$').hasMatch(normalized)
        ? normalized
        : '62539F';
  }

  static String _dohPreset(String? value) => switch (value) {
    'alidns' || 'dnspod' || 'cloudflare' || 'cf-gateway' || 'custom' => value!,
    _ => 'alidns',
  };

  /// 解析代理模式。
  ///
  /// [migrateSystemToDirect] 只在载入**没有迁移标记**的旧配置时为真：那时 'system'
  /// 无法区分「用户主动选的」与「旧默认值写进去的」（旧版 [toJson] 全量落盘，所以
  /// 每个老配置里都存着当时那个 'system'），一律按后者处理，改回不使用代理。
  /// 'custom' 不受影响 —— 它要求用户填过地址，是明确的主动选择。
  static String _proxyMode(
    String? value, {
    bool migrateSystemToDirect = false,
  }) => switch (value) {
    'custom' => 'custom',
    'system' => migrateSystemToDirect ? 'direct' : 'system',
    'direct' => 'direct',
    _ => 'direct',
  };

  static String _previewSource(String? value) => switch (value) {
    'auto' || 'default' => value!,
    // getchu 已停用：旧配置里存过的值统一回退到「自动」，避免打开就进死页面。
    _ => 'auto',
  };

  /// 解析镜像候选列表：逐条走 [_mirrorUrl] 校验、去重保序。
  ///
  /// [fallback] 是旧配置里的单个镜像 —— 老版本只存一个地址，升级后要把它并进
  /// 候选列表，否则用户会看到「候选列表是空的、但当前镜像还在用着」。
  static List<String> _mirrorList(Object? value, {String fallback = ''}) {
    final urls = <String>[];
    if (value is List) {
      for (final item in value) {
        final url = _mirrorUrl(item is String ? item : null);
        if (url.isNotEmpty && !urls.contains(url)) urls.add(url);
      }
    }
    if (fallback.isNotEmpty && !urls.contains(fallback))
      urls.insert(0, fallback);
    return urls;
  }

  static String _mirrorUrl(String? value) {
    final normalized = value?.trim().replaceAll(RegExp(r'/+$'), '') ?? '';
    final uri = Uri.tryParse(normalized);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      return '';
    }
    return normalized;
  }

  AppSettings copyWith({
    AppThemeMode? themeMode,
    String? baseUrl,
    int? preferredQuality,
    bool? resumePlayback,
    bool? autoPlayOnOpen,
    bool? keyframesEnabled,
    AppLanguage? language,
    PlayerEngine? playerEngine,
    bool? hardwareAcceleration,
    String? hardwareDecoder,
    VideoRenderer? videoRenderer,
    VideoView? videoView,
    List<String>? customParameters,
    SuperResolutionMode? superResolutionMode,
    bool? autoUpdate,
    bool? useUpdateMirror,
    AppThemeColor? themeColor,
    String? customThemeColor,
    bool? useMonetColors,
    bool? amoledMode,
    double? textScale,
    double? downloadSpeedLimitMbps,
    int? concurrentDownloads,
    bool? autoGroupDownloads,
    bool? groupNameFromSeries,
    bool? groupNameTraditional,
    String? downloadPath,
    String? comicDownloadPath,
    double? defaultPlaybackSpeed,
    double? playbackVolume,
    bool? dialogueEnhance,
    double? longPressPlaybackSpeed,
    int? playerControlsTimeoutSeconds,
    double? seekSensitivity,
    bool? appLockEnabled,
    bool? emergencyExitEnabled,
    bool? hideFromRecents,
    bool? commentsEnabled,
    List<String>? blockedCommentKeywords,
    bool? comicMode,
    String? previewSource,
    String? videoBaseUrl,
    bool? useBuiltInHosts,
    String? customHosts,
    bool? useEch,
    bool? useCustomMirrorSite,
    String? customMirrorSite,
    List<String>? customMirrorSites,
    bool? appendCustomMirrorPath,
    bool? useAddressRanking,
    bool? useDoh,
    String? dohPreset,
    String? dohCustomUrl,
    String? dohBootstrapIps,
    int? dohTimeoutSeconds,
    String? proxyMode,
    String? customProxy,
    bool? useCompactSearchCards,
    bool? expandHomeVideoCards,
    bool? useSystemTitleBar,
    bool? minimizeToTray,
    bool? globalHotkeysEnabled,
    Map<String, String>? hotkeyBindings,
    bool? hotkeyDefaultsMigrated,
    bool? proxyDefaultsMigrated,
    WindowBackdrop? windowBackdrop,
    ProfileBannerMode? profileBannerMode,
    String? profileBannerPath,
    bool? notificationsEnabled,
    MpvGpuApi? gpuApi,
    String? localMediaDirectory,
    bool? dlnaReceiverEnabled,
    List<String>? homeQuickCategories,
    bool? homeQuickCategoriesCustomized,
    List<String>? blockedVideoTitleKeywords,
    List<String>? blockedAuthors,
    List<String>? blockedVideoTags,
    int? minimumVideoDurationSeconds,
    int? minimumVideoViews,
    bool? exemptSubscribedAuthors,
    bool? applyRecommendationFiltersToRelated,
    bool? applyRecommendationFiltersToSearch,
    List<String>? blockedCommentUsers,
    bool? incognitoPlayback,
    bool? autoPlayNext,
    bool? loopPlayback,
    bool? autoPictureInPicture,
    VideoAspectRatio? videoAspectRatio,
    int? videoRotation,
    VideoColorPreset? videoColorPreset,
    double? videoBrightness,
    double? videoContrast,
    double? videoSaturation,
    double? videoGamma,
    int? skipSeconds,
    bool? webDavEnabled,
    bool? webDavHistorySync,
    bool? webDavFavoriteSync,
    bool? webDavComicSync,
    bool? webDavAutoSync,
    int? lastWebDavSyncAt,
    String? webDavUrl,
    String? webDavUsername,
    String? webDavPassword,
    bool? developerMode,
  }) => AppSettings(
    themeMode: themeMode ?? this.themeMode,
    baseUrl: baseUrl ?? this.baseUrl,
    preferredQuality: preferredQuality ?? this.preferredQuality,
    resumePlayback: resumePlayback ?? this.resumePlayback,
    autoPlayOnOpen: autoPlayOnOpen ?? this.autoPlayOnOpen,
    keyframesEnabled: keyframesEnabled ?? this.keyframesEnabled,
    language: language ?? this.language,
    playerEngine: playerEngine ?? this.playerEngine,
    hardwareAcceleration: hardwareAcceleration ?? this.hardwareAcceleration,
    hardwareDecoder: hardwareDecoder ?? this.hardwareDecoder,
    videoRenderer: videoRenderer ?? this.videoRenderer,
    videoView: videoView ?? this.videoView,
    customParameters: customParameters ?? this.customParameters,
    superResolutionMode: superResolutionMode ?? this.superResolutionMode,
    autoUpdate: autoUpdate ?? this.autoUpdate,
    useUpdateMirror: useUpdateMirror ?? this.useUpdateMirror,
    themeColor: themeColor ?? this.themeColor,
    customThemeColor: customThemeColor ?? this.customThemeColor,
    useMonetColors: useMonetColors ?? this.useMonetColors,
    amoledMode: amoledMode ?? this.amoledMode,
    textScale: textScale ?? this.textScale,
    downloadSpeedLimitMbps:
        downloadSpeedLimitMbps ?? this.downloadSpeedLimitMbps,
    concurrentDownloads: concurrentDownloads ?? this.concurrentDownloads,
    autoGroupDownloads: autoGroupDownloads ?? this.autoGroupDownloads,
    groupNameFromSeries: groupNameFromSeries ?? this.groupNameFromSeries,
    groupNameTraditional: groupNameTraditional ?? this.groupNameTraditional,
    downloadPath: downloadPath ?? this.downloadPath,
    comicDownloadPath: comicDownloadPath ?? this.comicDownloadPath,
    defaultPlaybackSpeed: defaultPlaybackSpeed ?? this.defaultPlaybackSpeed,
    playbackVolume: playbackVolume ?? this.playbackVolume,
    dialogueEnhance: dialogueEnhance ?? this.dialogueEnhance,
    longPressPlaybackSpeed:
        longPressPlaybackSpeed ?? this.longPressPlaybackSpeed,
    playerControlsTimeoutSeconds:
        playerControlsTimeoutSeconds ?? this.playerControlsTimeoutSeconds,
    seekSensitivity: seekSensitivity ?? this.seekSensitivity,
    appLockEnabled: appLockEnabled ?? this.appLockEnabled,
    emergencyExitEnabled: emergencyExitEnabled ?? this.emergencyExitEnabled,
    hideFromRecents: hideFromRecents ?? this.hideFromRecents,
    commentsEnabled: commentsEnabled ?? this.commentsEnabled,
    blockedCommentKeywords:
        blockedCommentKeywords ?? this.blockedCommentKeywords,
    comicMode: comicMode ?? this.comicMode,
    previewSource: previewSource ?? this.previewSource,
    videoBaseUrl: videoBaseUrl ?? this.videoBaseUrl,
    useBuiltInHosts: useBuiltInHosts ?? this.useBuiltInHosts,
    customHosts: customHosts ?? this.customHosts,
    useEch: useEch ?? this.useEch,
    useCustomMirrorSite: useCustomMirrorSite ?? this.useCustomMirrorSite,
    customMirrorSite: customMirrorSite ?? this.customMirrorSite,
    customMirrorSites: customMirrorSites ?? this.customMirrorSites,
    appendCustomMirrorPath:
        appendCustomMirrorPath ?? this.appendCustomMirrorPath,
    useAddressRanking: useAddressRanking ?? this.useAddressRanking,
    useDoh: useDoh ?? this.useDoh,
    dohPreset: dohPreset ?? this.dohPreset,
    dohCustomUrl: dohCustomUrl ?? this.dohCustomUrl,
    dohBootstrapIps: dohBootstrapIps ?? this.dohBootstrapIps,
    dohTimeoutSeconds: dohTimeoutSeconds ?? this.dohTimeoutSeconds,
    proxyMode: proxyMode ?? this.proxyMode,
    customProxy: customProxy ?? this.customProxy,
    useCompactSearchCards: useCompactSearchCards ?? this.useCompactSearchCards,
    expandHomeVideoCards: expandHomeVideoCards ?? this.expandHomeVideoCards,
    useSystemTitleBar: useSystemTitleBar ?? this.useSystemTitleBar,
    minimizeToTray: minimizeToTray ?? this.minimizeToTray,
    globalHotkeysEnabled: globalHotkeysEnabled ?? this.globalHotkeysEnabled,
    hotkeyBindings: hotkeyBindings ?? this.hotkeyBindings,
    hotkeyDefaultsMigrated:
        hotkeyDefaultsMigrated ?? this.hotkeyDefaultsMigrated,
    proxyDefaultsMigrated: proxyDefaultsMigrated ?? this.proxyDefaultsMigrated,
    windowBackdrop: windowBackdrop ?? this.windowBackdrop,
    profileBannerMode: profileBannerMode ?? this.profileBannerMode,
    profileBannerPath: profileBannerPath ?? this.profileBannerPath,
    notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
    gpuApi: gpuApi ?? this.gpuApi,
    localMediaDirectory: localMediaDirectory ?? this.localMediaDirectory,
    dlnaReceiverEnabled: dlnaReceiverEnabled ?? this.dlnaReceiverEnabled,
    homeQuickCategories: homeQuickCategories ?? this.homeQuickCategories,
    homeQuickCategoriesCustomized:
        homeQuickCategoriesCustomized ?? this.homeQuickCategoriesCustomized,
    blockedVideoTitleKeywords:
        blockedVideoTitleKeywords ?? this.blockedVideoTitleKeywords,
    blockedAuthors: blockedAuthors ?? this.blockedAuthors,
    blockedVideoTags: blockedVideoTags ?? this.blockedVideoTags,
    minimumVideoDurationSeconds:
        minimumVideoDurationSeconds ?? this.minimumVideoDurationSeconds,
    minimumVideoViews: minimumVideoViews ?? this.minimumVideoViews,
    exemptSubscribedAuthors:
        exemptSubscribedAuthors ?? this.exemptSubscribedAuthors,
    applyRecommendationFiltersToRelated:
        applyRecommendationFiltersToRelated ??
        this.applyRecommendationFiltersToRelated,
    applyRecommendationFiltersToSearch:
        applyRecommendationFiltersToSearch ??
        this.applyRecommendationFiltersToSearch,
    blockedCommentUsers: blockedCommentUsers ?? this.blockedCommentUsers,
    incognitoPlayback: incognitoPlayback ?? this.incognitoPlayback,
    autoPlayNext: autoPlayNext ?? this.autoPlayNext,
    loopPlayback: loopPlayback ?? this.loopPlayback,
    autoPictureInPicture: autoPictureInPicture ?? this.autoPictureInPicture,
    videoAspectRatio: videoAspectRatio ?? this.videoAspectRatio,
    videoRotation: videoRotation ?? this.videoRotation,
    videoColorPreset: videoColorPreset ?? this.videoColorPreset,
    videoBrightness: videoBrightness ?? this.videoBrightness,
    videoContrast: videoContrast ?? this.videoContrast,
    videoSaturation: videoSaturation ?? this.videoSaturation,
    videoGamma: videoGamma ?? this.videoGamma,
    skipSeconds: skipSeconds ?? this.skipSeconds,
    webDavEnabled: webDavEnabled ?? this.webDavEnabled,
    webDavHistorySync: webDavHistorySync ?? this.webDavHistorySync,
    webDavFavoriteSync: webDavFavoriteSync ?? this.webDavFavoriteSync,
    webDavComicSync: webDavComicSync ?? this.webDavComicSync,
    webDavAutoSync: webDavAutoSync ?? this.webDavAutoSync,
    lastWebDavSyncAt: lastWebDavSyncAt ?? this.lastWebDavSyncAt,
    webDavUrl: webDavUrl ?? this.webDavUrl,
    webDavUsername: webDavUsername ?? this.webDavUsername,
    webDavPassword: webDavPassword ?? this.webDavPassword,
    developerMode: developerMode ?? this.developerMode,
  );
}

class SettingsStore {
  SettingsStore(this._store);
  final JsonStore _store;
  static const _fileName = 'setting.json';

  Future<AppSettings> load() async {
    final settings = AppSettings.fromJson(await _store.read(_fileName));
    final downloadPath = await normalizeDownloadPath(settings.downloadPath);
    if (downloadPath == settings.downloadPath) return settings;
    final normalized = settings.copyWith(downloadPath: downloadPath);
    await save(normalized);
    return normalized;
  }

  Future<void> save(AppSettings value) async =>
      _store.write(_fileName, value.toJson());
}
