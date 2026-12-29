import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/data/local/update_installer.dart';
import 'package:han1me_win_plus/src/data/remote/update_checker.dart';
import 'package:han1me_win_plus/src/features/shared/update_dialog.dart';

class _FakeUpdateInstaller extends UpdateInstaller {
  _FakeUpdateInstaller({required this.handler}) : super(Dio());

  final Future<bool> Function({
    required ValueChanged<double?> onProgress,
    ValueChanged<UpdateInstallStage>? onStage,
    ValueChanged<UpdateDownloadProgress>? onDownloadProgress,
    CancelToken? cancelToken,
    String? fallbackUrl,
    Future<void> Function()? beforeExit,
  }) handler;

  @override
  Future<bool> downloadAndInstall(
    String url,
    ValueChanged<double?> onProgress, {
    bool useMirror = true,
    String? expectedSha256,
    String? targetVersion,
    ValueChanged<UpdateInstallStage>? onStage,
    ValueChanged<UpdateDownloadProgress>? onDownloadProgress,
    CancelToken? cancelToken,
    String? fallbackUrl,
    Future<void> Function()? beforeExit,
  }) => handler(
    onProgress: onProgress,
    onStage: onStage,
    onDownloadProgress: onDownloadProgress,
    cancelToken: cancelToken,
    fallbackUrl: fallbackUrl,
    beforeExit: beforeExit,
  );
}

void main() {
  final sampleUpdate = UpdateInfo(
    tagName: 'v2.2.0',
    htmlUrl: 'https://github.com/shilonyin/Han1meWinPlus/releases/tag/v2.2.0',
    body: '- 新增一体化自动静默更新\n- 优化字体与深浅主题对比度',
    createdAt: '2026-12-27T08:00:00Z',
    downloadUrl:
        'https://github.com/shilonyin/Han1meWinPlus/releases/download/v2.2.0/Han1meWinPlus-Setup.exe',
    prerelease: false,
    sha256: 'a' * 64,
  );

  Widget wrap(Widget child) => MaterialApp(
    theme: appTheme(
      null,
      AppThemeColor.white.seedColor(''),
      brightness: Brightness.dark,
      variant: AppThemeColor.white.schemeVariant,
      neutralSurfaces: AppThemeColor.white.neutralSurfaces,
    ),
    locale: const Locale('zh'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );

  testWidgets('更新弹窗展示标题、发布日期、内陷说明框与操作按钮，点击安装原位切换进度条', (tester) async {
    final gate = Completer<bool>();
    ValueChanged<UpdateInstallStage>? stageSink;
    ValueChanged<double?>? progressSink;
    ValueChanged<UpdateDownloadProgress>? bytesSink;

    final fake = _FakeUpdateInstaller(
      handler: ({
        required onProgress,
        onStage,
        onDownloadProgress,
        cancelToken,
        fallbackUrl,
        beforeExit,
      }) {
        stageSink = onStage;
        progressSink = onProgress;
        bytesSink = onDownloadProgress;
        onStage?.call(UpdateInstallStage.downloading);
        return gate.future;
      },
    );

    await tester.pumpWidget(
      wrap(
        UpdateAvailableDialog(
          update: sampleUpdate,
          useMirror: true,
          installer: fake,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Han1meWinPlus 2.2.0 已发布'), findsOneWidget);
    expect(find.text('发布于 2026/12/27'), findsOneWidget);
    expect(find.text('更新说明'), findsOneWidget);
    expect(find.byKey(const Key('update_dialog_notes_box')), findsOneWidget);
    expect(find.byKey(const Key('update_hint_area')), findsOneWidget);
    expect(find.text('安装'), findsOneWidget);
    expect(find.text('稍后'), findsOneWidget);

    await tester.tap(find.byKey(const Key('update_dialog_install_button')));
    await tester.pump();

    expect(find.byKey(const Key('update_dialog_progress_bar')), findsOneWidget);
    expect(find.text('正在下载...'), findsOneWidget);

    progressSink?.call(0.5);
    bytesSink?.call(
      const UpdateDownloadProgress(
        receivedBytes: 15 * 1024 * 1024,
        totalBytes: 30 * 1024 * 1024,
      ),
    );
    await tester.pump();
    expect(find.textContaining('50%'), findsOneWidget);

    stageSink?.call(UpdateInstallStage.installing);
    await tester.pump();
    expect(find.text('正在安装...'), findsOneWidget);
    expect(find.text('正在校验并安装...'), findsOneWidget);
    // 校验安装阶段说明框与标题保持在原位不跳动。
    expect(find.byKey(const Key('update_dialog_notes_box')), findsOneWidget);

    gate.complete(true);
    await tester.pumpAndSettle();
  });

  testWidgets('下载失败时在原位显示错误提示并允许重试', (tester) async {
    final fake = _FakeUpdateInstaller(
      handler: ({
        required onProgress,
        onStage,
        onDownloadProgress,
        cancelToken,
        fallbackUrl,
        beforeExit,
      }) async {
        throw const SocketException('network down');
      },
    );

    await tester.pumpWidget(
      wrap(
        UpdateAvailableDialog(
          update: sampleUpdate,
          useMirror: true,
          installer: fake,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('update_dialog_install_button')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('update_error_area')), findsOneWidget);
    expect(find.text('重试安装'), findsOneWidget);
  });

  testWidgets('缺少校验值时按钮明确显示打开发布页，并传入发布页地址', (tester) async {
    final gate = Completer<bool>();
    String? fallbackPage;
    final fake = _FakeUpdateInstaller(
      handler: ({
        required onProgress,
        onStage,
        onDownloadProgress,
        cancelToken,
        fallbackUrl,
        beforeExit,
      }) async {
        fallbackPage = fallbackUrl;
        return gate.future;
      },
    );
    final updateWithoutDigest = UpdateInfo(
      tagName: sampleUpdate.tagName,
      htmlUrl: sampleUpdate.htmlUrl,
      body: sampleUpdate.body,
      createdAt: sampleUpdate.createdAt,
      downloadUrl: sampleUpdate.downloadUrl,
      prerelease: false,
    );

    await tester.pumpWidget(
      wrap(
        UpdateAvailableDialog(
          update: updateWithoutDigest,
          useMirror: true,
          installer: fake,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('打开发布页'), findsOneWidget);
    expect(find.textContaining('安装'), findsNothing);
    await tester.tap(find.byKey(const Key('update_dialog_install_button')));
    await tester.pump(const Duration(seconds: 1));
    expect(fallbackPage, sampleUpdate.htmlUrl);
    expect(find.text('正在打开...'), findsOneWidget);
    expect(find.byKey(const ValueKey('update_progress_area')), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    gate.completeError(StateError('failed'));
    await tester.pumpAndSettle();
    expect(find.text('重试打开'), findsOneWidget);
  });
}
