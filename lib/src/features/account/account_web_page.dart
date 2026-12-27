import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/loading_indicators.dart';
import '../../data/remote/han1me_api.dart';
import '../../data/remote/webview_environment.dart';
import '../settings/settings_controller.dart';
import '../shared/sub_page_back_button.dart';

class AccountWebPage extends ConsumerWidget {
  const AccountWebPage({super.key, required this.path, required this.title});

  final String path;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final baseUrl = ref.watch(settingsProvider).valueOrNull?.resolvedBaseUrl ?? 'https://hanime1.me';
    final environment = ref.watch(webViewEnvironmentProvider);
    return Scaffold(
      appBar: subPageAppBar(context, title: Text(title)),
      body: environment.when(
        loading: () => const Center(child: M3EContainedLoadingIndicator()),
        error: (_, __) => _buildWebView(baseUrl, null),
        data: (webViewEnvironment) => _buildWebView(baseUrl, webViewEnvironment),
      ),
    );
  }

  Widget _buildWebView(String baseUrl, WebViewEnvironment? webViewEnvironment) =>
      InAppWebView(
        webViewEnvironment: webViewEnvironment,
        initialUrlRequest: URLRequest(url: WebUri('$baseUrl$path')),
        initialSettings: InAppWebViewSettings(
          javaScriptEnabled: true,
          domStorageEnabled: true,
          thirdPartyCookiesEnabled: true,
          userAgent: Han1meApi.userAgent,
        ),
      );
}
