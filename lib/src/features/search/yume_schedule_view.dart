import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../app/app_page_colors.dart';
import '../../core/app_radius.dart';
import '../../domain/models/video.dart';
import '../shared/cinema_hero_backdrop.dart';
import '../shared/hero_theme.dart';
import '../shared/video_card.dart';
import '../shared/app_image_cache.dart';
import '../shared/press_scale.dart';

/// 放送表的排版风格（时间线 / 海报）。
enum ScheduleLayout { timeline, poster }

const _posterCardAspectRatio = 3 / 4;

/// 把 han1me 的相对上传时间推算成具体日期，用于按日期分组。
DateTime? parseUploadTime(String? uploadTime) {
  final t = (uploadTime ?? '').trim();
  if (t.isEmpty) return null;
  final now = DateTime.now();
  int? num(String pattern) =>
      int.tryParse(RegExp(pattern).firstMatch(t)?.group(1) ?? '');
  if (t.contains('分钟前')) {
    return now.subtract(Duration(minutes: num(r'(\d+)') ?? 0));
  }
  if (t.contains('剛剛') || t.contains('刚刚')) return now;
  if (t.contains('小时前')) {
    return now.subtract(Duration(hours: num(r'(\d+)') ?? 0));
  }
  if (t.contains('昨天')) return now.subtract(const Duration(days: 1));
  if (t.contains('天前')) {
    return now.subtract(Duration(days: num(r'(\d+)') ?? 0));
  }
  if (t.contains('週前') || t.contains('周前')) {
    return now.subtract(Duration(days: (num(r'(\d+)') ?? 0) * 7));
  }
  if (t.contains('個月前') || t.contains('个月前')) {
    return now.subtract(Duration(days: (num(r'(\d+)') ?? 0) * 30));
  }
  return null;
}

/// 日期标题（「11月23日星期一」）。
String scheduleDateTitle(DateTime date) {
  const weekdays = ['星期一', '星期二', '星期三', '星期四', '星期五', '星期六', '星期日'];
  return '${date.month}月${date.day}日${weekdays[date.weekday - 1]}';
}

/// 放送表 Hero 的背景层。
///
/// 独立于前景与滚动内容，位置和高度不依赖结果数据；换封面时保留 [CinemaHeroBackdrop]
/// 的 State，由内部交叉淡入处理，避免整块背景先被移除再等待新图解码。
class WeeboxScheduleHeroBackdrop extends StatelessWidget {
  const WeeboxScheduleHeroBackdrop({
    required this.coverUrls,
    required this.background,
    required this.height,
    super.key,
  });

  final List<String> coverUrls;
  final Color background;
  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: RepaintBoundary(
        child: CinemaHeroBackdrop(
          coverUrls: coverUrls,
          background: background,
          indicatorBottom: heroIsDark(context)
              ? cinemaHeroBackdropOverflow - 30
              : 26,
        ),
      ),
    );
  }
}

/// Weebox 放送表风格 Hero：大标题 + 描述。
///
/// 背景由调用方垫在滚动视图外并随页面上移；本组件只占位前景文案。
/// 若背景留在滚动内容里，首帧布局未完成或空结果内容不足一屏时，Hero 会失去
/// 完整的背景区域，因此这里不再依赖结果数据来撑出画面。
class WeeboxScheduleHero extends StatelessWidget {
  const WeeboxScheduleHero({
    required this.height,
    required this.pageGutter,
    super.key,
  });

  final double height;
  final double pageGutter;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: pageGutter,
            right: pageGutter,
            bottom: 0,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '放送表',
                        style: TextStyle(
                          fontSize: 52,
                          height: 1.1,
                          fontWeight: FontWeight.w900,
                          color: heroInkOf(context),
                          shadows: heroTitleShadowsOf(context),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        '你的列表中本周没有放送。开启铃铛或将动画加入追番列表，即可在这里看到。',
                        style: TextStyle(
                          fontSize: 14,
                          color: heroInkSubtleOf(context),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 按具体日期的选择器（Weebox 放送表的「11月23日」胶囊）。
class WeeboxDatePicker extends StatelessWidget {
  const WeeboxDatePicker({
    required this.dates,
    required this.groups,
    required this.selected,
    required this.onSelect,
    super.key,
  });

  final List<DateTime> dates;
  final Map<DateTime, List<VideoCard>> groups;
  final DateTime? selected;
  final ValueChanged<DateTime?> onSelect;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final date in dates)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: _DateChip(
                date: date,
                count: groups[date]?.length ?? 0,
                thumbnail: groups[date]?.first.coverUrl,
                selected: selected == date,
                onTap: () => onSelect(selected == date ? null : date),
              ),
            ),
        ],
      ),
    );
  }
}

class _DateChip extends StatelessWidget {
  const _DateChip({
    required this.date,
    required this.count,
    required this.thumbnail,
    required this.selected,
    required this.onTap,
  });

  final DateTime date;
  final int count;
  final String? thumbnail;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = selected
        ? const Color(0xFF9FBFB5)
        : heroCardFillOf(context);
    final fg = selected ? const Color(0xFF10201A) : heroInkOf(context);
    final sub = selected ? const Color(0xFF3C5450) : heroInkSubtleOf(context);
    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.all(AppRadius.lg),
        side: selected ? BorderSide.none : heroCardBorderOf(context),
      ),
      child: PressScale(child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.all(AppRadius.lg),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${date.month}月${date.day}日',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: fg,
                ),
              ),
              const SizedBox(height: 4),
              Text('$count 集', style: TextStyle(fontSize: 12, color: sub)),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: AppRadius.all(AppRadius.xs),
                child: SizedBox(
                  width: 48,
                  height: 32,
                  child: thumbnail != null && thumbnail!.isNotEmpty
                      ? AppCachedNetworkImage(
                          imageUrl: thumbnail!,
                          width: 48,
                          height: 32,
                          memCacheWidth: 96,
                          fit: BoxFit.cover,
                          placeholder: (_, __) => const ColoredBox(
                            color: Color(0x22000000),
                          ),
                          errorWidget: (_, __, ___) => const ColoredBox(
                            color: Color(0x22000000),
                          ),
                        )
                      : const ColoredBox(color: Color(0x22000000)),
                ),
              ),
            ],
          ),
        ),
      )),
    );
  }
}

/// 排版切换：时间线 / 海报。
class WeeboxLayoutSwitch extends StatelessWidget {
  const WeeboxLayoutSwitch({
    required this.layout,
    required this.onChanged,
    super.key,
  });

  final ScheduleLayout layout;
  final ValueChanged<ScheduleLayout> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: heroInkOf(context).withValues(alpha: .05),
        borderRadius: AppRadius.all(AppRadius.pill),
        border: Border.all(
          color: heroInkSubtleOf(context).withValues(alpha: .20),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _LayoutSegment(
            label: '时间线',
            selected: layout == ScheduleLayout.timeline,
            onTap: () => onChanged(ScheduleLayout.timeline),
          ),
          _LayoutSegment(
            label: '海报',
            selected: layout == ScheduleLayout.poster,
            onTap: () => onChanged(ScheduleLayout.poster),
          ),
        ],
      ),
    );
  }
}

class _LayoutSegment extends StatelessWidget {
  const _LayoutSegment({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 88,
      height: 36,
      child: Material(
        color: selected ? const Color(0xFF9FBFB5) : Colors.transparent,
        borderRadius: AppRadius.all(AppRadius.pill),
        child: PressScale(child: InkWell(
          onTap: onTap,
          borderRadius: AppRadius.all(AppRadius.pill),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected
                    ? const Color(0xFF10201A)
                    : heroInkSubtleOf(context),
              ),
            ),
          ),
        )),
      ),
    );
  }
}

/// 内容区：按日期分组显示（「11月23日星期一」标题 + 该日期的番剧），
/// 排版切换时间线 / 海报。
class WeeboxScheduleBody extends StatelessWidget {
  const WeeboxScheduleBody({
    required this.groups,
    required this.layout,
    required this.pageGutter,
    super.key,
  });

  /// 按具体日期分组的番剧（倒序）。
  final Map<DateTime, List<VideoCard>> groups;
  final ScheduleLayout layout;
  final double pageGutter;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final entry in groups.entries) ...[
          Padding(
            padding: EdgeInsets.fromLTRB(pageGutter, 16, pageGutter, 4),
            child: Text(
              scheduleDateTitle(entry.key),
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: heroInkOf(context),
              ),
            ),
          ),
          switch (layout) {
            ScheduleLayout.poster => _PosterGrid(items: entry.value),
            ScheduleLayout.timeline => Padding(
              padding: EdgeInsets.symmetric(horizontal: pageGutter),
              child: _TimelineList(
                items: entry.value,
                date: entry.key,
              ),
            ),
          },
        ],
      ],
    );
  }
}

/// 海报网格：封面 + 标题 + 更新时间。
class _PosterGrid extends StatelessWidget {
  const _PosterGrid({required this.items});

  final List<VideoCard> items;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final columns = width >= 1600
        ? 8
        : (width >= 1200 ? 7 : (width >= 900 ? 6 : 4));
    return VideoCardGrid(
      videos: items,
      cardsPerRow: columns,
      horizontal: true,
      coverAspectRatio: _posterCardAspectRatio,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      bottomPadding: 0,
      itemBuilder: (context, index, video, _) => VideoCardTile(
        video: video,
        horizontal: true,
        coverAspectRatio: _posterCardAspectRatio,
        onTap: video.id.isEmpty
            ? null
            : () => context.push('/video/${video.id}'),
      ),
    );
  }
}

String _weekdayShort(DateTime date) {
  const labels = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
  return labels[date.weekday - 1];
}

/// 时间线列表：连续竖线贯穿同一天的卡片，日期和圆点逐行对齐。
class _TimelineList extends StatelessWidget {
  const _TimelineList({required this.items, required this.date});

  final List<VideoCard> items;
  final DateTime date;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned(
          left: 100,
          top: 24,
          bottom: 24,
          child: Container(
            width: 2,
            color: heroInkSubtleOf(context).withValues(alpha: .18),
          ),
        ),
        Column(
          children: [
            for (final video in items) _TimelineRow(video: video, date: date),
          ],
        ),
      ],
    );
  }
}

class _TimelineRow extends StatelessWidget {
  const _TimelineRow({required this.video, required this.date});

  final VideoCard video;
  final DateTime date;

  @override
  Widget build(BuildContext context) {
    final subtle = heroInkSubtleOf(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: ClipRRect(
        borderRadius: AppRadius.all(AppRadius.lg),
        child: Stack(
          children: [
            // 右侧渐变封面背景：封面模糊放大 + 从左清晰到右透明的渐变遮罩。
            Positioned.fill(
              child: Row(
                children: [
                  const Spacer(),
                  Expanded(
                    flex: 2,
                    child: ShaderMask(
                      shaderCallback: (rect) => const LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: [Colors.transparent, Colors.black87],
                      ).createShader(rect),
                      blendMode: BlendMode.dstIn,
                      child: AppCachedNetworkImage(
                        imageUrl: video.coverUrl,
                        memCacheWidth: 640,
                        fit: BoxFit.cover,
                        errorWidget: (_, __, ___) =>
                            const ColoredBox(color: Colors.transparent),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // 左侧时间线（按真实日期排）+ 封面 + 标题 + 时间 + Details。
            Material(
              color: heroCardFillOf(context),
              shape: RoundedRectangleBorder(
                borderRadius: AppRadius.all(AppRadius.lg),
                side: heroCardBorderOf(context),
              ),
              child: PressScale(child: InkWell(
                onTap: () => context.push('/video/${video.id}'),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 92,
                        height: 80,
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    '${date.month}/${date.day}',
                                    maxLines: 1,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: heroInkOf(context),
                                    ),
                                    textAlign: TextAlign.right,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    _weekdayShort(date),
                                    maxLines: 1,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: subtle,
                                    ),
                                    textAlign: TextAlign.right,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Container(
                              width: 10,
                              height: 10,
                              decoration: BoxDecoration(
                                color: const Color(0xFF9FBFB5),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: heroScrimOf(context),
                                  width: 2,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 20),
                      ClipRRect(
                        borderRadius: AppRadius.all(AppRadius.sm),
                        child: SizedBox(
                          width: 96,
                          height: 64,
                          child: AppCachedNetworkImage(
                            imageUrl: video.coverUrl,
                            width: 96,
                            height: 64,
                            memCacheWidth: 192,
                            fit: BoxFit.cover,
                            errorWidget: (_, __, ___) => ColoredBox(
                              color: AppPageColors.dark,
                              child: const Icon(Symbols.image_rounded, size: 22),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              video.displayTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: heroInkOf(context),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              [
                                if (video.rating?.isNotEmpty == true)
                                  '评分 ${video.rating}',
                                if (video.artist?.isNotEmpty == true)
                                  video.artist!,
                              ].join('  ·  '),
                              style: TextStyle(fontSize: 12, color: subtle),
                            ),
                          ],
                        ),
                      ),
                      FilledButton.tonal(
                        onPressed: () => context.push('/video/${video.id}'),
                        child: const Text('Details'),
                      ),
                    ],
                  ),
                ),
              )),
            ),
          ],
        ),
      ),
    );
  }
}
