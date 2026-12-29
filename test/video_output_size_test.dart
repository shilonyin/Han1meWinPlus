import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/configured_media_kit_video_player.dart';
import 'package:han1me_win_plus/src/core/settings.dart';

void main() {
  test('平滑档按自定义参数最后一次有效赋值核对缩放器，未指定时核对默认值', () {
    const custom = AppSettings(customParameters: ['scale=bilinear', 'dscale=mitchell', ' scale = lanczos ', 'scale']);
    expect(PlayerSuperResolution.expectedScale(custom), 'lanczos');
    expect(PlayerSuperResolution.expectedScale(const AppSettings()), 'ewa_lanczossharp');
    expect(PlayerSuperResolution.expectedScale(const AppSettings(customParameters: ['scale=bilinear'])), 'bilinear');
    expect(PlayerSuperResolution.matchesScale(custom, 'lanczos'), isTrue);
    expect(PlayerSuperResolution.matchesScale(custom, 'ewa_lanczossharp'), isFalse);
    expect(PlayerSuperResolution.matchesScale(const AppSettings(customParameters: ['scale=invalid']), 'bilinear'), isFalse);
    expect(PlayerSuperResolution.matchesScale(const AppSettings(customParameters: ['scale=']), ''), isFalse);
  });

  test('热池按创建时参数匹配，编辑、删除和改变重复项顺序后均不得沿用原实例', () {
    final args = ['scale=lanczos', 'scale=bilinear'];
    final config = AppSettings(customParameters: args);
    final player = PlayerSuperResolution(config);
    addTearDown(player.dispose);
    expect(player.renderSignature, PlayerSuperResolution.renderConfigSignature(config.copyWith(videoBrightness: 10)));
    expect(player.renderSignature, isNot(PlayerSuperResolution.renderConfigSignature(const AppSettings())));
    expect(player.renderSignature, isNot(PlayerSuperResolution.renderConfigSignature(config.copyWith(customParameters: args.reversed.toList()))));
    args[1] = 'scale=mitchell';
    expect(player.renderSignature, isNot(PlayerSuperResolution.renderConfigSignature(config)));
  });

  test('切档预调整可放大，失败后恢复原尺寸，重试成功再放大，4K 和嵌入不放大', () async {
    final player = PlayerSuperResolution();
    addTearDown(player.dispose);
    const quality = AppSettings(superResolutionMode: SuperResolutionMode.quality);
    expect(player.enhanceOutput(), isFalse);
    expect(player.enhanceOutput(switchingTo: quality), isTrue);
    await player.apply(quality, (_) async => true);
    expect(player.enhanceOutput(), isTrue);
    expect(player.enhanceOutput(switchingTo: const AppSettings()), isFalse);
    await player.apply(quality, (_) async => false);
    expect(player.enhanceOutput(), isFalse);
    await player.apply(quality, (_) async => true);
    expect(player.enhanceOutput(), isTrue);
    expect(player.enhanceOutput(switchingTo: quality.copyWith(videoRenderer: VideoRenderer.mediacodecEmbed)), isFalse);
    player.updateSourceSize(3840, 2160);
    expect(player.enhanceOutput(), isFalse);
    expect(player.enhanceOutput(switchingTo: quality), isFalse);
  });

  test('暂停调尺寸只重绘当前帧，不步进或恢复播放', () async {
    final calls = <List<String>>[];
    await refreshPausedVideoFrame(
      stillPaused: () => true,
      read: (name) async => name == 'seekable' ? 'yes' : 'no',
      command: (args) async => calls.add(args),
    );
    expect(calls, [
      ['seek', '0', 'relative+exact'],
    ]);
  });

  test('连续暂停重绘只做原位定位，最后一次读取期间恢复播放则跳过', () async {
    var paused = true;
    final commands = <List<String>>[];
    for (var i = 0; i < 3; i++) {
      await refreshPausedVideoFrame(
        stillPaused: () => paused,
        read: (name) async {
          if (name == 'seekable') return 'yes';
          if (i == 2) paused = false;
          return 'no';
        },
        command: (args) async => commands.add(args),
      );
    }
    expect(commands, [
      ['seek', '0', 'relative+exact'],
      ['seek', '0', 'relative+exact'],
    ]);
  });

  test('不可定位、正在跳转或等待时切源的播放器不会收到暂停重绘命令', () async {
    for (final scenario in ['live', 'seeking', 'switch', 'playing']) {
      var paused = scenario != 'playing';
      final calls = <List<String>>[];
      await refreshPausedVideoFrame(
        stillPaused: () => paused,
        read: (name) async {
          if (scenario == 'switch') paused = false;
          if (name == 'seekable') return scenario == 'live' ? 'no' : 'yes';
          return scenario == 'seeking' ? 'yes' : 'no';
        },
        command: (args) async => calls.add(args),
      );
      expect(calls, isEmpty, reason: scenario);
    }
  });

  test('首次原尺寸无需重建，普通尺寸切换单次下发，videoParams 重置后同尺寸才补重置', () async {
    final output = VideoOutputSize();
    final calls = <(int?, int?)>[];
    Future<bool> resize((int, int)? target) => output.apply(
      target,
      setSize: ({width, height}) async => calls.add((width, height)),
      isCurrent: () => true,
    );
    expect(await resize(null), isFalse);
    // 首次从原尺寸放大，无需先无参重置，直接单次下发目标尺寸。
    expect(await resize((1920, 1080)), isTrue);
    expect(await resize((1920, 1080)), isFalse);
    // 全屏/窗口切换（不同非空尺寸），直接单次下发，不触发双重纹理重建。
    expect(await resize((2560, 1440)), isTrue);
    // videoParams 变化把原生层打回原尺寸后，目标仍为同尺寸时必须先无参重置再下发。
    output.markNativeReset();
    expect(output.matches((2560, 1440)), isFalse);
    expect(await resize((2560, 1440)), isTrue);
    expect(await resize(null), isTrue);
    expect(await resize(null), isFalse);
    expect(calls, [
      (1920, 1080),
      (2560, 1440),
      (null, null),
      (2560, 1440),
      (null, null),
    ]);
  });

  test('轻量预览作用域通过 Zone 隔离且不泄露到外部', () async {
    expect(ConfiguredMediaKitVideoPlayer.isLightweightScope, isFalse);
    final inside = await ConfiguredMediaKitVideoPlayer.runLightweight(() async {
      await Future<void>.delayed(Duration.zero);
      return ConfiguredMediaKitVideoPlayer.isLightweightScope;
    });
    expect(inside, isTrue);
    expect(ConfiguredMediaKitVideoPlayer.isLightweightScope, isFalse);
  });

  test('重置时切源不再调用旧播放器，调尺寸失败后可以重试', () async {
    final output = VideoOutputSize();
    const target = (1920, 1080);
    var current = true;
    var calls = 0;
    final applied = await output.apply(
      target,
      setSize: ({width, height}) async {
        calls++;
        current = false;
      },
      isCurrent: () => current,
    );
    expect(applied, isFalse);
    expect(calls, 1);
    await expectLater(output.apply(
      target,
      setSize: ({width, height}) async {
        if (width != null) throw StateError('resize failed');
      },
      isCurrent: () => true,
    ), throwsStateError);
    expect(output.matches(target), isFalse);
    expect(await output.apply(
      target,
      setSize: ({width, height}) async {},
      isCurrent: () => true,
    ), isTrue);
  });

  test('超分连续切档只执行首尾两次，前一档失败不阻塞后续请求', () async {
    final updates = SuperResolutionUpdates();
    final started = Completer<void>();
    final release = Completer<void>();
    final applied = <int>[];
    final first = updates.schedule(() async {
      started.complete();
      await release.future;
      applied.add(1);
      throw StateError('disposed');
    });
    await started.future;
    final mid = updates.schedule(() async => applied.add(2));
    final last = updates.schedule(() async => applied.add(3));
    final failed = expectLater(first, throwsStateError);
    release.complete();
    await Future.wait([failed, mid, last]);
    expect(applied, [1, 3]);
  });

  test('清空着色器命令必须使用 libmpv clr 操作名并带齐四个参数', () {
    expect(clearGlslShadersCommand, [
      'change-list',
      'glsl-shaders',
      'clr',
      '',
    ]);
  });
}
