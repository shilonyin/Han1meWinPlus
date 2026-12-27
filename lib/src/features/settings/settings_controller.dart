import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/media_player_initializer.dart';
import '../../core/playback_speed_policy.dart';
import '../../core/settings.dart';
import '../../core/video_language.dart';
import '../../core/window_chrome.dart';
import '../../data/han1me_repository.dart';
import '../../data/local/json_store.dart';
import '../../data/remote/han1me_http_client.dart';
import '../../data/remote/windows_http_overrides.dart';
import '../comics/comic_download_service.dart';

final settingsStoreProvider = Provider((_) => SettingsStore(JsonStore()));

final settingsProvider = AsyncNotifierProvider<SettingsController, AppSettings>(SettingsController.new);

class SettingsController extends AsyncNotifier<AppSettings> {
  SettingsController([this._initial, this.networkAlreadySynced = false]);
  final AppSettings? _initial;
  final bool networkAlreadySynced;

  @override
  Future<AppSettings> build() async {
    final settings = _initial ?? await ref.read(settingsStoreProvider).load();
    if (!networkAlreadySynced) {
      await _syncNetworkSettings(settings);
    }
    await _syncVideoLanguage(settings);
    ComicDownloadService.instance.updateRoot(settings.comicDownloadPath);
    return settings;
  }

  AppSettings get _current => state.value ?? const AppSettings();

  Future<void> saveChanges(AppSettings Function(AppSettings current) transform) async {
    final current = _current;
    final requested = transform(current);
    final next = PlaybackSpeedPolicy.isHarmonyOs && requested.playerEngine != PlayerEngine.libMpv
        ? requested.copyWith(playerEngine: PlayerEngine.libMpv)
        : requested;
    state = AsyncData(next);
    await ref.read(settingsStoreProvider).save(next);
    MediaPlayerInitializer.update(next);
    ComicDownloadService.instance.updateRoot(next.comicDownloadPath);
    if (current.playerEngine != next.playerEngine) MediaPlayerInitializer.apply(next);
    if (current.useSystemTitleBar != next.useSystemTitleBar) await WindowChrome.setUseSystemTitleBar(next.useSystemTitleBar);
    if (_networkSettingsChanged(current, next)) await _syncNetworkSettings(next);
    if (current.language != next.language || current.resolvedBaseUrl != next.resolvedBaseUrl) {
      await _syncVideoLanguage(next);
      if (current.language != next.language) {
        ref.read(han1meRepositoryProvider).clearVideoDetailCache();
      }
    }
  }

  Future<void> replace(AppSettings settings) async {
    final next = PlaybackSpeedPolicy.isHarmonyOs && settings.playerEngine != PlayerEngine.libMpv
        ? settings.copyWith(playerEngine: PlayerEngine.libMpv)
        : settings;
    state = AsyncData(next);
    await ref.read(settingsStoreProvider).save(next);
    MediaPlayerInitializer.update(next);
    ComicDownloadService.instance.updateRoot(next.comicDownloadPath);
    MediaPlayerInitializer.apply(next);
    await WindowChrome.setUseSystemTitleBar(next.useSystemTitleBar);
    await _syncNetworkSettings(next);
    await _syncVideoLanguage(next);
  }

  Future<void> _syncVideoLanguage(AppSettings settings) async {
    final value = videoLanguageCookieValue(settings.language);
    Han1meHttpClient.updateVideoLanguageValue(value);
    await Han1meHttpClient.ensureVideoLanguage(
      settings.resolvedBaseUrl,
      value: value,
    );
  }

  bool _networkSettingsChanged(AppSettings current, AppSettings next) =>
      current.useBuiltInHosts != next.useBuiltInHosts ||
      current.customHosts != next.customHosts ||
      current.useEch != next.useEch ||
      current.useAddressRanking != next.useAddressRanking ||
      current.useDoh != next.useDoh ||
      current.dohPreset != next.dohPreset ||
      current.dohCustomUrl != next.dohCustomUrl ||
      current.dohBootstrapIps != next.dohBootstrapIps ||
      current.dohTimeoutSeconds != next.dohTimeoutSeconds ||
      current.proxyMode != next.proxyMode ||
      current.customProxy != next.customProxy;

  Future<void> _syncNetworkSettings(AppSettings settings) {
    WindowsHttpOverrides.invalidateSystemProxyCache();
    return Han1meHttpClient().setNetworkSettings(useBuiltInHosts: settings.useBuiltInHosts, useDoh: settings.useDoh, dohPreset: settings.dohPreset, dohCustomUrl: settings.dohCustomUrl, dohBootstrapIps: settings.dohBootstrapIps, dohTimeoutSeconds: settings.dohTimeoutSeconds, proxyMode: settings.proxyMode, customProxy: settings.customProxy, useAddressRanking: settings.useAddressRanking, customHosts: settings.customHosts, useEch: settings.useEch);
  }
}
