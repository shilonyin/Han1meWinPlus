// 分组合并（issue #21）：把一组的任务并进另一组，然后删掉源组。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/data/local/download_repository.dart';
import 'package:han1me_win_plus/src/domain/models/download.dart';
import 'package:han1me_win_plus/src/domain/models/video.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';

class _Settings extends SettingsController {
  _Settings(this.downloadPath);
  final String downloadPath;
  @override
  Future<AppSettings> build() async => AppSettings(downloadPath: downloadPath);
}

class _Controller extends DownloadController {
  @override
  void scheduleForTest() {}
}

VideoDetail _detail(String id) => VideoDetail(
      id: id,
      title: '第 $id 集',
      coverUrl: '',
      sources: const [],
      tags: const [],
      playlist: const [],
      related: const [],
    );

VideoSource _source(String id) => VideoSource(quality: '1080', url: 'https://example.invalid/$id.mp4');

void main() {
  late Directory root;
  late ProviderContainer container;

  Future<_Controller> use() async {
    root = await Directory.systemTemp.createTemp('merge_test_');
    await File('${root.path}/download_store.json').writeAsString('{"groups":[],"tasks":[]}');
    container = ProviderContainer(overrides: [
      settingsProvider.overrideWith(() => _Settings(root.path)),
      downloadProvider.overrideWith(_Controller.new),
    ]);
    addTearDown(() async {
      await container.read(downloadProvider.notifier).flushForTest();
      container.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (await root.exists()) await root.delete(recursive: true);
    });
    await container.read(downloadProvider.future);
    return container.read(downloadProvider.notifier) as _Controller;
  }

  DownloadState state() => container.read(downloadProvider).requireValue;

  test('重新下载保留原有分组，并可加入新分组', () async {
    final controller = await use();
    final a = (await controller.addGroup('A', DownloadGroupSort.defaultOrder))!;
    final b = (await controller.addGroup('B', DownloadGroupSort.defaultOrder))!;
    final c = (await controller.addGroup('C', DownloadGroupSort.defaultOrder))!;
    await controller.create(_detail('e1'), _source('e1'), a);
    await controller.setTaskGroups({'e1'}, {a, b});
    await controller.create(_detail('e1'), _source('e1'), 'default');
    expect(state().tasks.single.groupIds, {a, b});
    await controller.create(_detail('e1'), _source('e1'), c);
    expect(state().tasks.single.groupIds, {a, b, c});
  });

  test('移动多集只移除来源标签，目标消失时保留原分组', () async {
    final controller = await use();
    final a = (await controller.addGroup('A', DownloadGroupSort.defaultOrder))!;
    final b = (await controller.addGroup('B', DownloadGroupSort.defaultOrder))!;
    final c = (await controller.addGroup('C', DownloadGroupSort.defaultOrder))!;
    await controller.create(_detail('e1'), _source('e1'), a);
    await controller.create(_detail('e2'), _source('e2'), a);
    await controller.setTaskGroups({'e1'}, {a, c});
    await controller.moveTasks({'e1', 'e2'}, 'missing', fromGroup: a);
    expect(state().tasks.firstWhere((t) => t.id == 'e1').groupIds, {a, c});
    await controller.moveTasks({'e1', 'e2'}, b, fromGroup: a);
    expect(state().tasks.firstWhere((t) => t.id == 'e1').groupIds, {b, c});
    expect(state().tasks.firstWhere((t) => t.id == 'e2').groupIds, {b});
    expect(state().groups.map((g) => g.id), contains(a));
  });

  test('合并多个来源，保留其他标签', () async {
    final controller = await use();
    final a = (await controller.addGroup('A', DownloadGroupSort.defaultOrder))!;
    final b = (await controller.addGroup('B', DownloadGroupSort.defaultOrder))!;
    final c = (await controller.addGroup('C', DownloadGroupSort.defaultOrder))!;
    await controller.create(_detail('e1'), _source('e1'), a);
    await controller.create(_detail('e2'), _source('e2'), b);
    await controller.mergeGroups({a, b}, c);
    expect(state().tasks.every((t) => t.groupIds.single == c), isTrue);
    expect(state().groups.map((g) => g.id), unorderedEquals(['default', c]));
  });

  test('合并分组：任务搬过去，源组消失，目标组还在', () async {
    final controller = await use();
    final a = await controller.addGroup('组 A', DownloadGroupSort.defaultOrder);
    final b = await controller.addGroup('组 B', DownloadGroupSort.defaultOrder);
    expect(a, isNotNull);
    expect(b, isNotNull);
    await controller.create(_detail('e1'), _source('e1'), a!);
    await controller.create(_detail('e2'), _source('e2'), a);

    await controller.mergeGroups({a}, b!);

    final s = state();
    // 源组被删掉，目标组保留。
    expect(s.groups.map((g) => g.id), isNot(contains(a)));
    expect(s.groups.map((g) => g.id), contains(b));
    // 两条任务都归到目标组，且不再带源组标签。
    expect(s.tasks, hasLength(2));
    for (final task in s.tasks) {
      expect(task.groupIds, contains(b));
      expect(task.groupIds, isNot(contains(a)));
    }
  });

  test('合并后落盘内容与内存一致', () async {
    final controller = await use();
    final a = await controller.addGroup('组 A', DownloadGroupSort.defaultOrder);
    final b = await controller.addGroup('组 B', DownloadGroupSort.defaultOrder);
    await controller.create(_detail('e1'), _source('e1'), a!);
    await controller.mergeGroups({a}, b!);
    await controller.flushForTest();
    final disk = jsonDecode(await File('${root.path}/download_store.json').readAsString()) as Map<String, dynamic>;
    final groups = (disk['groups'] as List).cast<Map<String, dynamic>>();
    expect(groups.map((g) => g['id']), isNot(contains(a)), reason: '源组不该留在磁盘上');
    expect(groups.map((g) => g['id']), contains(b));
    final task = (disk['tasks'] as List).single as Map<String, dynamic>;
    expect((task['groupIds'] as List), contains(b));
  });

  test('合并到默认分组 / 空源组 都是无操作', () async {
    final controller = await use();
    final a = await controller.addGroup('组 A', DownloadGroupSort.defaultOrder);
    await controller.create(_detail('e1'), _source('e1'), a!);
    await controller.mergeGroups({a}, 'default');
    expect(state().groups.map((g) => g.id), contains(a), reason: 'default 不是可合并目标');
    await controller.mergeGroups({}, a);
    expect(state().groups.map((g) => g.id), contains(a), reason: '空源组不做事');
  });
}
