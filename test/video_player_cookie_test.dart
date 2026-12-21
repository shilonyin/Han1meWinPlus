import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_http_client.dart';
import 'package:han1me_win_plus/src/features/video/video_player_panel.dart';

void main() {
  test('独立媒体 CDN 播放不查询 WebView 也不跨站附带主站 Cookie', () {
    expect(
      playerCookieUrls(
        sourceUrl: 'https://vdownload.hembed.com/1781-720p.mp4?secure=abc',
        watchUrl: 'https://hanime1.me/watch?v=1781',
        getchuTrailer: false,
      ),
      isEmpty,
    );
    expect(
      playerCookieUrls(
        sourceUrl: 'https://1497203185.rsc.cdn77.org/1781-720p.mp4?secure=abc',
        watchUrl: 'https://hanime1.me/watch?v=1781',
        getchuTrailer: false,
      ),
      isEmpty,
    );
  });

  test('同站点或镜像域片源仍查询片源与详情页 Cookie', () {
    expect(
      playerCookieUrls(
        sourceUrl: 'https://hanime1.me/stream/1781.mp4',
        watchUrl: 'https://hanime1.me/watch?v=1781',
        getchuTrailer: false,
      ),
      [
        'https://hanime1.me/stream/1781.mp4',
        'https://hanime1.me/watch?v=1781',
      ],
    );
    expect(
      playerCookieUrls(
        sourceUrl: 'https://www.getchu.com/sample.mp4',
        watchUrl: 'https://hanime1.me/watch?v=getchu-1',
        getchuTrailer: true,
      ),
      ['https://www.getchu.com/sample.mp4'],
    );
  });

  test('并发调用 WebView2 Cookie 串行锁时最大并发度恒为 1（issue #29）', () async {
    var active = 0;
    var maxActive = 0;
    final completed = <int>[];

    final futures = List.generate(6, (index) {
      return Han1meHttpClient.serializeWebViewCookieOp(() async {
        active++;
        if (active > maxActive) maxActive = active;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        active--;
        completed.add(index);
        return index;
      });
    });

    final results = await Future.wait(futures);
    expect(maxActive, 1);
    expect(results, [0, 1, 2, 3, 4, 5]);
    expect(completed, [0, 1, 2, 3, 4, 5]);
  });
}
