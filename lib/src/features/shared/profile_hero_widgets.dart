import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../account/profile_ambient_backdrop.dart';
import 'app_image_cache.dart';
import 'hero_banner_backdrop.dart';
import 'hero_image_filter.dart';
import 'hero_theme.dart';
import 'press_scale.dart';

/// 顶部浮层主导航高度，与 `AppShell` 保持一致。
const double profileHeroTopNavHeight = 64.0;

/// Hero 背景向下柔和溢出到页签栏后方的渐隐段高度，消除图底水平硬切线。
const double profileHeroBackdropOverflow = 88.0;

/// 宽屏频道头大头像半径（直径 128px，与右侧昵称、元信息及五胶囊按钮区上下齐平均衡）。
const double profileHeroAvatarRadius = 64.0;

/// 窄屏频道头头像半径（直径 88px）。
const double profileHeroCompactAvatarRadius = 44.0;

/// 推导页签栏下方内容区的防塌陷最小高度。
///
/// 当用户在较长的列表页签向下滚动浏览（使页签栏贴近顶栏下方），
/// 再切换到无内容或短内容页签时，保证内容区至少撑满页签栏以下剩余视口，
/// 使整页 `maxScrollExtent` 依然覆盖当前滚动偏移，彻底避免页签条与画面突然猛跳回顶。
double tabSectionMinBodyHeight(
  double viewportHeight, {
  double reservedTop = 180.0,
}) => (viewportHeight - reservedTop).clamp(280.0, double.infinity);

/// 将全宽顶通 Hero 背景层与前景滚动视图精准同步的布局容器。
///
/// 正常滚动由 [ScrollController] 逐帧驱动背景垂直平移（零通知延迟）；
/// 当列表内容高度缩短触发 Flutter 底层 `ScrollPosition.correctPixels` 静默修正偏移时，
/// [ScrollController] 不会触发 `notifyListeners`，此处叠加
/// `NotificationListener<ScrollMetricsNotification>` 捕获静默修正后的最新 `pixels`，
/// 彻底杜绝背景图滞留在旧滚动偏移导致顶部露黑或画面错位。
class ScrollSyncedHeroStack extends StatefulWidget {
  const ScrollSyncedHeroStack({
    super.key,
    required this.controller,
    required this.backdropHeight,
    required this.backdrop,
    required this.scrollable,
    this.overlays = const <Widget>[],
    this.fit = StackFit.loose,
  });

  final ScrollController controller;
  final double backdropHeight;
  final Widget backdrop;
  final Widget scrollable;
  final List<Widget> overlays;
  final StackFit fit;

  @override
  State<ScrollSyncedHeroStack> createState() => _ScrollSyncedHeroStackState();
}

class _ScrollSyncedHeroStackState extends State<ScrollSyncedHeroStack> {
  late final ValueNotifier<double> _offset = ValueNotifier<double>(
    _readOffset(widget.controller),
  );

  double _readOffset(ScrollController controller) =>
      controller.hasClients && controller.positions.length == 1
          ? controller.offset
          : 0.0;

  void _updateOffset(double next) {
    if ((_offset.value - next).abs() < 0.01) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final latest = _readOffset(widget.controller);
        if ((_offset.value - latest).abs() >= 0.01) {
          _offset.value = latest;
        }
      });
      return;
    }
    _offset.value = next;
  }

  void _syncFromController() => _updateOffset(_readOffset(widget.controller));

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_syncFromController);
  }

  @override
  void didUpdateWidget(covariant ScrollSyncedHeroStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_syncFromController);
      widget.controller.addListener(_syncFromController);
      _syncFromController();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncFromController);
    _offset.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: widget.fit,
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: widget.backdropHeight,
          child: IgnorePointer(
            child: ValueListenableBuilder<double>(
              valueListenable: _offset,
              child: RepaintBoundary(child: widget.backdrop),
              builder: (_, offset, child) => Transform.translate(
                offset: Offset(0, -offset),
                child: child,
              ),
            ),
          ),
        ),
        NotificationListener<ScrollMetricsNotification>(
          onNotification: (notification) {
            if (notification.depth == 0 &&
                notification.metrics.axis == Axis.vertical) {
              _updateOffset(notification.metrics.pixels);
            }
            return false;
          },
          child: widget.scrollable,
        ),
        ...widget.overlays,
      ],
    );
  }
}

/// 频道式 Hero 前景配色：深浅主题各自与主页 / 详情页 Hero 体系保持同源。
class ProfileHeroPalette {
  const ProfileHeroPalette({
    required this.isDark,
    required this.ink,
    required this.inkSubtle,
    required this.pillFill,
    required this.pillHoverFill,
    required this.pillBorder,
    required this.avatarFill,
    required this.avatarBorder,
    required this.editFill,
    required this.textShadows,
  });

  factory ProfileHeroPalette.of(BuildContext context) {
    final isDark = heroIsDark(context);
    if (isDark) {
      return ProfileHeroPalette(
        isDark: true,
        ink: Colors.white,
        inkSubtle: Colors.white.withValues(alpha: .78),
        pillFill: Colors.white.withValues(alpha: .14),
        pillHoverFill: Colors.white.withValues(alpha: .22),
        pillBorder: Colors.white.withValues(alpha: .10),
        avatarFill: Colors.white.withValues(alpha: .14),
        avatarBorder: Colors.white.withValues(alpha: .24),
        editFill: AppDesignTokens.pageBackgroundOf(context),
        textShadows: heroTitleShadowsOf(context),
      );
    }
    return ProfileHeroPalette(
      isDark: false,
      ink: heroInkOf(context),
      inkSubtle: heroInkSubtleOf(context),
      pillFill: AppDesignTokens.surfaceOf(context),
      pillHoverFill: AppDesignTokens.fieldFillOf(context),
      pillBorder: AppDesignTokens.strokeOf(context),
      avatarFill: AppDesignTokens.fieldFillOf(context),
      avatarBorder: AppDesignTokens.surfaceOf(context),
      editFill: AppDesignTokens.surfaceOf(context),
      textShadows: null,
    );
  }

  final bool isDark;
  final Color ink;
  final Color inkSubtle;
  final Color pillFill;
  final Color pillHoverFill;
  final Color pillBorder;
  final Color avatarFill;
  final Color avatarBorder;
  final Color editFill;
  final List<Shadow>? textShadows;
}

/// 频道式全宽顶通 Hero 背景层，供「我的」页与「作者」页共用。
///
/// 铺满窗口顶边与左右两侧（不额外套圆角框），支持本地静态图 / 动图、网络候选池自动筛选
/// 以及星夜 / 晴空默认插画，底部通过 32 阶 smoothstep 无缝融进 [pageBackground]。
///
/// 对于 [remoteCandidateUrls] 中的网络图片，会自动校验真实分辨率宽高比与左右柱边：
/// 竖屏图、过小糊图或带左右模糊/纯色柱状边（pillarbox）的图片会被静默跳过，
/// 自动顺延替换为下一张适合宽屏覆盖的横版高清图；全部候选不合条件时回落星夜/晴空远景。
class ProfileHeroBackdrop extends StatefulWidget {
  const ProfileHeroBackdrop({
    required this.isDark,
    required this.pageBackground,
    this.localImagePath,
    this.remoteCandidateUrls = const <String>[],
    this.onResolvedUrlChanged,
    this.onAllRemoteRejected,
    super.key,
  });

  final bool isDark;
  final Color pageBackground;
  final String? localImagePath;

  /// 按优先级排序的网络候选背景图地址列表；内部逐个筛选宽高比与柱边，挑出第一张合格横图。
  final List<String> remoteCandidateUrls;

  /// 当实际通过筛选并展示的网络图片地址变化时通知调用方。
  final ValueChanged<String?>? onResolvedUrlChanged;

  /// 当当前提供的非空 [remoteCandidateUrls] 全部因竖屏、柱边或加载失败被淘汰时通知调用方。
  final VoidCallback? onAllRemoteRejected;

  @override
  State<ProfileHeroBackdrop> createState() => _ProfileHeroBackdropState();
}

class _ProfileHeroBackdropState extends State<ProfileHeroBackdrop> {
  String? _approvedRemoteUrl;
  int _probeGeneration = 0;

  @override
  void initState() {
    super.initState();
    _syncCandidates();
  }

  @override
  void didUpdateWidget(covariant ProfileHeroBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.localImagePath != widget.localImagePath ||
        !listEquals(oldWidget.remoteCandidateUrls, widget.remoteCandidateUrls)) {
      _syncCandidates();
    }
  }

  @override
  void dispose() {
    _probeGeneration++;
    super.dispose();
  }

  List<String> _validCandidates() => [
    for (final raw in widget.remoteCandidateUrls)
      if (isValidNetworkImageUrl(raw.trim())) raw.trim(),
  ];

  void _notifyResolved(String? url, {bool defer = false}) {
    final callback = widget.onResolvedUrlChanged;
    if (callback == null) return;
    if (!defer) {
      callback(url);
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) callback(url);
    });
  }

  void _syncCandidates() {
    final generation = ++_probeGeneration;
    final hasLocal = (widget.localImagePath?.trim() ?? '').isNotEmpty;
    if (hasLocal) {
      if (_approvedRemoteUrl != null) {
        _approvedRemoteUrl = null;
        _notifyResolved(null, defer: true);
      }
      return;
    }

    final candidates = _validCandidates();
    if (candidates.isEmpty) {
      if (_approvedRemoteUrl != null) {
        _approvedRemoteUrl = null;
        _notifyResolved(null, defer: true);
      }
      return;
    }

    // 同步快速路径：若候选列表里靠前且无更早待测项的图已通过缓存校验，0ms 直接展示不闪烁。
    String? syncHit;
    var hasUncheckedBeforeHit = false;
    for (final url in candidates) {
      final cached = HeroImageEligibility.cachedFor(url);
      if (cached == true) {
        syncHit = url;
        break;
      }
      if (cached == null) {
        hasUncheckedBeforeHit = true;
        break;
      }
    }

    if (syncHit != null && !hasUncheckedBeforeHit) {
      if (_approvedRemoteUrl != syncHit) {
        _approvedRemoteUrl = syncHit;
        _notifyResolved(syncHit, defer: true);
      }
      return;
    }

    // 候选列表换新（如作者页点「换一张」或刚看完新影片）时，先稳稳保留当前已显示的合格图，
    // 等新候选校验通过后再原地无缝交叉淡入，不在中间闪回默认背景造成跳动。
    unawaited(_probeSequentially(candidates, generation));
  }

  Future<void> _probeSequentially(List<String> candidates, int generation) async {
    for (final url in candidates) {
      if (!mounted || generation != _probeGeneration) return;
      final eligible = await HeroImageEligibility.checkNetworkUrl(url);
      if (!mounted || generation != _probeGeneration) return;
      if (eligible) {
        if (_approvedRemoteUrl != url) {
          setState(() => _approvedRemoteUrl = url);
          _notifyResolved(url);
        }
        return;
      }
    }
    if (!mounted || generation != _probeGeneration) return;
    if (_approvedRemoteUrl != null) {
      setState(() => _approvedRemoteUrl = null);
      _notifyResolved(null);
    }
    widget.onAllRemoteRejected?.call();
  }

  /// GIF 与 WebP 可能是动图，不能传 `cacheWidth`（否则会被 `ResizeImage` 压成静态首帧）。
  bool _maybeAnimated(String filePath) {
    final lower = filePath.toLowerCase();
    return lower.endsWith('.gif') || lower.endsWith('.webp');
  }

  @override
  Widget build(BuildContext context) {
    final accent = AppDesignTokens.accentOf(context);
    final local = widget.localImagePath?.trim() ?? '';
    final hasLocal = local.isNotEmpty;
    final remote = hasLocal ? '' : (_approvedRemoteUrl ?? '');
    final hasRemote = remote.isNotEmpty;
    final hasPicture = hasLocal || hasRemote;

    final Widget visual;
    if (hasLocal) {
      visual = Image.file(
        File(local),
        key: ValueKey<String>('local:$local'),
        fit: BoxFit.cover,
        alignment: const Alignment(0, -0.2),
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        cacheWidth: _maybeAnimated(local) ? null : 1600,
        errorBuilder: (_, _, _) => ProfileAmbientBackdrop(
          isDark: widget.isDark,
          accent: accent,
          pageBackground: widget.pageBackground,
        ),
      );
    } else if (hasRemote) {
      // 不启用异步 faceFocus：全宽 Hero 大图显示后再异步重算对齐会产生肉眼可见的跳移。
      // 同时内部关闭二次 fadeIn 并开启 gaplessPlayback，交由外层唯一 AnimatedSwitcher 原地溶解。
      visual = AppCachedNetworkImage(
        key: ValueKey<String>('remote:$remote'),
        imageUrl: remote,
        fit: BoxFit.cover,
        alignment: const Alignment(0, -0.2),
        faceFocus: false,
        memCacheWidth: heroBannerDecodeWidth,
        fadeInDuration: Duration.zero,
        fadeOutDuration: Duration.zero,
        imageBuilder: (context, provider) => Image(
          image: provider,
          fit: BoxFit.cover,
          alignment: const Alignment(0, -0.2),
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
        ),
        placeholder: (_, _) => ProfileAmbientBackdrop(
          isDark: widget.isDark,
          accent: accent,
          pageBackground: widget.pageBackground,
        ),
        errorWidget: (_, _, _) => ProfileAmbientBackdrop(
          isDark: widget.isDark,
          accent: accent,
          pageBackground: widget.pageBackground,
        ),
      );
    } else {
      visual = ProfileAmbientBackdrop(
        key: ValueKey<String>('ambient:${widget.isDark}:${accent.toARGB32()}'),
        isDark: widget.isDark,
        accent: accent,
        pageBackground: widget.pageBackground,
      );
    }

    return ColoredBox(
      color: widget.pageBackground,
      child: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedSwitcher(
            duration: motionDuration(context, AppMotion.standard),
            switchInCurve: AppMotion.settle,
            switchOutCurve: AppMotion.unsettle,
            layoutBuilder: (currentChild, previousChildren) => Stack(
              fit: StackFit.expand,
              children: [
                ...previousChildren,
                if (currentChild != null) currentChild,
              ],
            ),
            child: visual,
          ),
          // 与主页 / 分类 / 详情页共享同一套 HeroCinemaScrim，保证全站 Hero 遮罩效果像素级一致。
          IgnorePointer(
            child: AnimatedOpacity(
              duration: motionDuration(context, AppMotion.standard),
              curve: AppMotion.settle,
              opacity: hasPicture ? 1 : 0,
              child: HeroCinemaScrim(
                background: widget.pageBackground,
                isDark: widget.isDark,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 参考图同款柔和半透明圆角胶囊操作按钮（支持主题高亮主钮与玻璃次钮两种形态）。
class ProfileHeroPillButton extends StatefulWidget {
  const ProfileHeroPillButton({
    required this.palette,
    this.icon,
    required this.label,
    required this.tooltip,
    required this.onPressed,
    this.primary = false,
    this.buttonKey,
    super.key,
  });

  final ProfileHeroPalette palette;
  final IconData? icon;
  final String label;
  final String tooltip;
  final VoidCallback? onPressed;

  /// 为真时使用主题强调色实心底 + 白字（如「个人中心」「账户设置」「关注」主操作）。
  final bool primary;
  final Key? buttonKey;

  @override
  State<ProfileHeroPillButton> createState() => _ProfileHeroPillButtonState();
}

class _ProfileHeroPillButtonState extends State<ProfileHeroPillButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final accent = AppDesignTokens.accentOf(context);
    final enabled = widget.onPressed != null;
    final Color fill;
    final Color foreground;
    final Border? border;
    if (widget.primary) {
      final onAccent = AppDesignTokens.onAccentOf(context);
      final hoverTint = onAccent == Colors.white
          ? Colors.white.withValues(alpha: .12)
          : Colors.black.withValues(alpha: .08);
      fill = enabled
          ? (_hovered ? Color.alphaBlend(hoverTint, accent) : accent)
          : accent.withValues(alpha: .42);
      foreground = enabled ? onAccent : onAccent.withValues(alpha: .72);
      border = null;
    } else {
      fill = _hovered && enabled ? palette.pillHoverFill : palette.pillFill;
      foreground = enabled ? palette.ink : palette.inkSubtle;
      border = palette.isDark ? null : Border.all(color: palette.pillBorder);
    }

    return Tooltip(
      message: widget.tooltip,
      waitDuration: AppMotion.tooltipDelay,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: PressScale(
          enabled: enabled,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              key: widget.buttonKey,
              borderRadius: BorderRadius.circular(AppRadius.pill),
              overlayColor: const WidgetStatePropertyAll(Colors.transparent),
              onTap: widget.onPressed,
              child: AnimatedContainer(
                duration: motionDuration(context, AppMotion.quick),
                curve: AppMotion.settle,
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: fill,
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                  border: border,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.icon != null) ...[
                      Icon(widget.icon, size: 16, color: foreground),
                      const SizedBox(width: 8),
                    ],
                    Text(
                      widget.label,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: foreground,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
