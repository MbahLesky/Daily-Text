import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'daily_text_service.dart';

/// Remembers the chosen language so the app and the background widget refresh
/// both use it. Only the locale is stored: WOL's region code is looked up from
/// [WolLanguage.supportedLanguages], so correcting a code there takes effect
/// for existing installs too.
class LanguagePreference {
  const LanguagePreference._();

  static const _key = 'selected_language_locale';

  static Future<WolLanguage> load() async {
    const languages = WolLanguage.supportedLanguages;
    try {
      final prefs = await SharedPreferences.getInstance();
      final locale = prefs.getString(_key);
      return languages.firstWhere(
        (language) => language.locale == locale,
        orElse: () => languages.first,
      );
    } catch (e) {
      debugPrint('LanguagePreference: Error loading language: $e');
      return languages.first;
    }
  }

  static Future<void> save(WolLanguage language) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, language.locale);
    } catch (e) {
      debugPrint('LanguagePreference: Error saving language: $e');
    }
  }
}
