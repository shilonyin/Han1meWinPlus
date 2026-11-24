import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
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
  final PageController _controller = PageController();
  Timer? _timer;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _restart();
  }

  @override
  void didUpdateWidget(covariant CinemaHeroBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 详情图是陆续加载回来的：数量变化后重启轮播，索引别越界。
    if (oldWidget.coverUrls.length != widget.coverUrls.length) {
      if (_index >= widget.coverUrls.length) {
        final nextIndex = widget.coverUrls.isEmpty
            ? 0
            : _index.clamp(0, widget.coverUrls.length - 1).toInt();
        _index = nextIndex;
        // 索引和 PageController 必须一起落到合法页，否则会出现图片在末页、
        // 橙色指示点却跳回第一页的错位。
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_controller.hasClients) return;
          _controller.jumpToPage(nextIndex);
          setState(() => _index = nextIndex);
        });
      }
      _restart();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _restart() {
    _timer?.cancel();
    if (widget.coverUrls.length < 2) return;
    _timer = Timer.periodic(const Duration(seconds: 7), (_) {
      if (!mounted || !_controller.hasClients) return;
      final next = (_index + 1) % widget.coverUrls.length;
      _controller.animateToPage(
        next,
        duration: AppMotion.page,
        curve: AppMotion.standardCurve,
      );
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
          PageView.builder(
            controller: _controller,
            itemCount: urls.length,
            onPageChanged: (i) => setState(() => _index = i),
            itemBuilder: (context, i) =>
                HeroBannerBackdrop(imageUrl: urls[i], background: background),
          ),
        if (urls.length > 1 && widget.showIndicators)
          Positioned(
            right: widget.indicatorRight,
            bottom: widget.indicatorBottom,
            child: Row(
              children: [
                for (var i = 0; i < urls.length; i++)
                  AnimatedContainer(
                    key: ValueKey('hero-indicator-$i'),
                    duration: AppMotion.brief,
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
              ],
            ),
          ),
      ],
    );
  }
}
