import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../../core/scroll_activity.dart';
import 'hero_theme.dart';
import 'hero_banner_backdrop.dart';

/// 分类页 hero 的视觉底层：横版背景图**自动轮播** + 左侧/底部底色 scrim。
///
/// [coverUrls] 由调用方喂入（分类页用各作品详情页的 player.poster 横版图），
/// 每 7 秒自动翻一张，与首页 `_CinemaHero` 同一节奏。列表为空（详情还没加载
/// 回来）时只显示深色底，**不回退竖版封面**，避免出现「先竖后横」的闪切。
class CinemaHeroBackdrop extends StatefulWidget {
  const CinemaHeroBackdrop({
    required this.coverUrls,
    this.background,
    this.indicatorBottom = 26.0,
    this.indicatorRight = 44.0,
    this.showIndicators = true,
    super.key,
  });

  final List<String> coverUrls;

  /// 遮罩透出的底色；调用方传所在页面的底色，端面才不会差出灰边。
  final Color? background;
  final double indicatorBottom;
  final double indicatorRight;
  final bool showIndicators;

  @override
  State<CinemaHeroBackdrop> createState() => _CinemaHeroBackdropState();
}

class _CinemaHeroBackdropState extends State<CinemaHeroBackdrop> {
  Timer? _timer;
  Timer? _resumeTimer;
  late final void Function() _removeScrollListener;
  int _index = 0;
  bool _motionEnabled = true;

  @override
  void initState() {
    super.initState();
    _removeScrollListener = ScrollActivityTracker.addListener(_pauseForScroll);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 分支切到后台 Offstage 时 TickerMode(false) 会生效，这里同步停掉轮播 Timer，
    // 防止后台常驻分支每 7 秒解码 1280px 大图挤占前台缓存。
    final nextEnabled = motionEnabledOf(context);
    if (nextEnabled != _motionEnabled || (_timer == null && nextEnabled)) {
      _motionEnabled = nextEnabled;
      if (!_motionEnabled) {
        _timer?.cancel();
        _timer = null;
        _resumeTimer?.cancel();
        _resumeTimer = null;
      } else {
        _restart();
      }
    }
  }

  @override
  void didUpdateWidget(covariant CinemaHeroBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 详情图是陆续加载回来的：数量变化后重启轮播，索引别越界。
    if (oldWidget.coverUrls.length != widget.coverUrls.length) {
      if (_index >= widget.coverUrls.length) {
        // 保持「落到最后一页」而不是归零：列表变短时用户看到的还是同一批内容，
        // 跳回第一页会莫名其妙地重头开始。
        _index = widget.coverUrls.isEmpty
            ? 0
            : _index.clamp(0, widget.coverUrls.length - 1).toInt();
      }
      _restart();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _resumeTimer?.cancel();
    _removeScrollListener();
    super.dispose();
  }

  void _pauseForScroll() {
    _timer?.cancel();
    _resumeTimer?.cancel();
    if (!_motionEnabled) return;
    _resumeTimer = Timer(const Duration(milliseconds: 360), () {
      if (mounted && _motionEnabled) _restart();
    });
  }

  void _selectIndex(int index) {
    if (index == _index || index < 0 || index >= widget.coverUrls.length) {
      return;
    }
    setState(() => _index = index);
    _restart();
  }

  void _restart() {
    _timer?.cancel();
    _timer = null;
    if (!_motionEnabled || widget.coverUrls.length < 2) return;
    _timer = Timer.periodic(const Duration(seconds: 7), (_) {
      if (!mounted || !_motionEnabled) return;
      // 只推进索引，过渡交给 AnimatedSwitcher。
      setState(() => _index = (_index + 1) % widget.coverUrls.length);
    });
  }

  @override
  Widget build(BuildContext context) {
    final urls = widget.coverUrls;
    final background = widget.background ?? heroScrimOf(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (urls.isEmpty)
          ColoredBox(color: background)
        else
          // 交叉淡入，而不是整页滑动：
          //   * 滑动时每一页都是全屏大图，合成压力集中在移动的几百毫秒里，会掉帧；
          //   * 淡入淡出同时只挂 1–2 张，没有位移合成，帧率稳得多；
          //   * 观感更像「背景在呼吸」，而不是「相册翻页」。
          AnimatedSwitcher(
            duration: motionDuration(context, AppMotion.page),
            switchInCurve: AppMotion.standardCurve,
            switchOutCurve: AppMotion.standardCurve,
            child: HeroBannerBackdrop(
              key: ValueKey(urls[_index % urls.length]),
              imageUrl: urls[_index % urls.length],
              background: background,
            ),
          ),
        if (urls.length > 1 && widget.showIndicators)
          Positioned(
            right: widget.indicatorRight,
            bottom: widget.indicatorBottom,
            child: Row(
              children: [
                for (var i = 0; i < urls.length; i++)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _selectIndex(i),
                    child: MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: AnimatedContainer(
                        key: ValueKey('hero-indicator-$i'),
                        duration: motionDuration(context, AppMotion.brief),
                        margin: const EdgeInsets.only(left: 6),
                        height: 6,
                        width: i == _index ? 22 : 6,
                        decoration: BoxDecoration(
                          color: i == _index
                              ? AppDesignTokens.accentOf(context)
                              : heroInkSubtleOf(context),
                          borderRadius: BorderRadius.circular(AppRadius.xs),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
