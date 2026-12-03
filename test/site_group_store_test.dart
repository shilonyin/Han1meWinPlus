import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/local/site_group_store.dart';

void main() {
  test('AV 源下线后，遗留的 jav 空组被丢掉，默认站点点组和用户自建空组保留', () {
    final stored = [
      const SiteGroup(id: defaultSiteGroupId, hosts: ['https://hanime1.com']),
      const SiteGroup(id: javSiteGroupId, hosts: ['https://jav.example']),
      const SiteGroup(id: 'g1', name: '我的分组', hosts: []),
    ];
    final aligned = SiteGroupStore.align(stored, comicMode: false);
    expect(aligned.any((g) => g.id == javSiteGroupId), isFalse, reason: 'AV 视频源分组已整类下线');
    expect(aligned.firstWhere((g) => g.id == defaultSiteGroupId).hosts, contains('https://hanime1.com'));
    expect(aligned.any((g) => g.id == 'g1'), isTrue, reason: '用户自建的空分组要保留');
  });
}
