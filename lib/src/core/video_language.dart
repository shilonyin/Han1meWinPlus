import 'dart:ui' show PlatformDispatcher;

import 'settings.dart';

/// 官网决定动漫简/繁字幕版本的 Cookie 键名。
const videoLanguageCookieName = 'user_lang';

/// 把应用语言映射到官网 `user_lang` Cookie 值（`zhs` 简体 / `zht` 繁体）。
String videoLanguageCookieValue(AppLanguage language) => switch (language) {
  AppLanguage.simplifiedChinese => 'zhs',
  AppLanguage.traditionalChinese => 'zht',
  AppLanguage.english => 'zhs',
  AppLanguage.system => _systemPrefersTraditional() ? 'zht' : 'zhs',
};

bool _systemPrefersTraditional() {
  final locale = PlatformDispatcher.instance.locale;
  if (locale.languageCode != 'zh') return false;
  return locale.scriptCode == 'Hant' ||
      const {'TW', 'HK', 'MO'}.contains(locale.countryCode);
}
