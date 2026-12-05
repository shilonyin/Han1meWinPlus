// 回归测试：视频卡片按下时只有封面缩放，标题与作者行不动。
//
// 背景：`PressScale` 原本包在整张卡外面，按下去时标题、作者行、评分一起缩到 .96 ——
// 文字整行位移、字重发虚。现在缩放只作用在 `_cover` 里，文字那一块不参与。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/domain/models/video.dart';
import 'package:han1me_win_plus/src/features/shared/press_scale.dart';
import 'package:han1me_win_plus/src/features/shared/video_card.dart';

const _video = VideoCard(
  id: 'v1',
  title: '测试标题',
  coverUrl: '',
  artist: '测试作者',
);

void main() {
  testWidgets('标题不在任何 PressScale 里：按下时不缩放', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(width: 240, child: VideoCardTile(video: _video)),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    for (final label in ['测试标题', '测试作者']) {
      final text = find.text(label);
      expect(text, findsOneWidget);
      expect(
        find.ancestor(of: text, matching: find.byType(PressScale)),
        findsNothing,
        reason: '「$label」是文字，按下时不该跟着缩放',
      );
    }
  });

  testWidgets('封面在 PressScale 里：按下时缩放', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(width: 240, child: VideoCardTile(video: _video)),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final cover = find.byType(ClipRRect);
    expect(cover, findsWidgets);
    expect(
      find.ancestor(of: cover.first, matching: find.byType(PressScale)),
      findsWidgets,
      reason: '封面要按下缩放',
    );
  });
}
