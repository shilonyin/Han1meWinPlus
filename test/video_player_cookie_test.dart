import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/features/video/video_player_panel.dart';

void main() {
  test('站点视频播放同时查询 CDN 与详情页域名的 Cookie', () {
    expect(
      playerCookieUrls(
        sourceUrl: 'https://vdownload.hembed.com/1781-720p.mp4',
        watchUrl: 'https://hanime1.me/watch?v=1781',
        getchuTrailer: false,
      ),
      [
        'https://vdownload.hembed.com/1781-720p.mp4',
        'https://hanime1.me/watch?v=1781',
      ],
    );
  });
}
