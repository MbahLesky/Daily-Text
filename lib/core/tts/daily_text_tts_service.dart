import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/daily_text/data/daily_text.dart';
import 'speech_text.dart';
import 'tts_voice.dart';

enum TtsState { stopped, playing, paused }

/// Service managing Text-to-Speech playback for the JW daily scripture and commentary.
class DailyTextTtsService {
  DailyTextTtsService() {
    _initTts();
  }

  final FlutterTts _flutterTts = FlutterTts();

  final ValueNotifier<TtsState> stateNotifier =
      ValueNotifier<TtsState>(TtsState.stopped);

  final ValueNotifier<double> speechRateNotifier =
      ValueNotifier<double>(1.0);

  final ValueNotifier<String> currentSectionNotifier =
      ValueNotifier<String>('');

  bool _isInitialized = false;

  static const _voicePrefPrefix = 'tts_voice_';

  TtsVoice? _activeVoice;
  String _activeLocale = 'e';
  String _activeText = '';

  void _initTts() {
    if (_isInitialized) return;

    _flutterTts.setStartHandler(() {
      stateNotifier.value = TtsState.playing;
    });

    _flutterTts.setCompletionHandler(() {
      stateNotifier.value = TtsState.stopped;
      currentSectionNotifier.value = '';
    });

    _flutterTts.setPauseHandler(() {
      stateNotifier.value = TtsState.paused;
    });

    _flutterTts.setContinueHandler(() {
      stateNotifier.value = TtsState.playing;
    });

    _flutterTts.setCancelHandler(() {
      stateNotifier.value = TtsState.stopped;
      currentSectionNotifier.value = '';
    });

    _flutterTts.setErrorHandler((msg) {
      debugPrint('TTS Error: $msg');
      if (_activeVoice?.needsNetwork ?? false) {
        _retryWithOfflineVoice();
        return;
      }
      stateNotifier.value = TtsState.stopped;
      currentSectionNotifier.value = '';
    });

    _isInitialized = true;
  }

  /// Maps Watchtower library locale code to TTS language tag.
  static String mapLanguage(String locale) {
    switch (locale.toLowerCase()) {
      case 'e':
        return 'en-US';
      case 'pgw':
        return 'en-NG'; // Nigerian / West African English
      case 's':
        return 'es-ES';
      case 'f':
        return 'fr-FR';
      case 'x':
        return 'de-DE';
      case 't':
        return 'pt-BR';
      case 'i':
        return 'it-IT';
      case 'j':
        return 'ja-JP';
      case 'tg':
        return 'fil-PH';
      case 'u':
        return 'ru-RU';
      default:
        return 'en-US';
    }
  }

  /// Voices available for [locale], most natural first.
  Future<List<TtsVoice>> voicesFor(String locale) async {
    try {
      final raw = await _flutterTts.getVoices as List<dynamic>? ?? const [];
      final voices = raw.whereType<Map>().map(TtsVoice.fromMap).nonNulls.toList();
      return TtsVoice.rank(voices, mapLanguage(locale));
    } catch (e) {
      debugPrint('Error listing voices: $e');
      return const [];
    }
  }

  /// The voice used for [locale]: the user's choice if it is still installed,
  /// otherwise the most natural one.
  Future<TtsVoice?> selectedVoice(String locale) async {
    final voices = await voicesFor(locale);
    if (voices.isEmpty) return null;
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('$_voicePrefPrefix$locale');
    return voices.firstWhere((v) => v.name == saved, orElse: () => voices.first);
  }

  /// Remembers [voice] for [locale] and plays [sample] so it can be judged.
  Future<void> chooseVoice(String locale, TtsVoice voice, String sample) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('$_voicePrefPrefix$locale', voice.name);
    await stop();
    await _speak(SpeechText.scripture(sample, locale: locale), locale, voice);
  }

  Future<void> _speak(String text, String locale, TtsVoice? voice) async {
    _activeText = text;
    _activeLocale = locale;
    _activeVoice = voice;

    await _flutterTts.setLanguage(mapLanguage(locale));
    if (voice != null) {
      await _flutterTts.setVoice({'name': voice.name, 'locale': voice.locale});
    }
    // Default rate: 0.5 in flutter_tts corresponds to normal 1.0x speed on Android/iOS
    await _flutterTts.setSpeechRate((speechRateNotifier.value * 0.5).clamp(0.1, 1.0));
    await _flutterTts.setPitch(1.0);
    await _flutterTts.setVolume(1.0);

    stateNotifier.value = TtsState.playing;
    await _flutterTts.speak(text);
  }

  /// Online voices fail without a connection, so start again with the best
  /// voice stored on the phone.
  Future<void> _retryWithOfflineVoice() async {
    final voices = await voicesFor(_activeLocale);
    final offline = voices.where((v) => !v.needsNetwork).firstOrNull;
    try {
      await _speak(_activeText, _activeLocale, offline);
    } catch (e) {
      debugPrint('Error retrying with an offline voice: $e');
      stateNotifier.value = TtsState.stopped;
    }
  }

  /// Starts speaking the given [dailyText].
  /// If [full] is true, speaks date, scripture, and commentary.
  /// If [full] is false, speaks only date and theme scripture.
  Future<void> speakDailyText(
    DailyText dailyText, {
    bool full = true,
  }) async {
    try {
      await stop();

      final dateSpeech = dailyText.dateTitle.isNotEmpty
          ? dailyText.dateTitle
          : 'Today\'s scripture';

      final buffer = StringBuffer();
      buffer.writeln(dateSpeech);
      buffer.writeln('. ');
      buffer.writeln(SpeechText.scripture(dailyText.scripture, locale: dailyText.locale));

      if (full && dailyText.comment.isNotEmpty) {
        buffer.writeln('. ');
        buffer.writeln(SpeechText.comment(dailyText.comment));
      }

      currentSectionNotifier.value = full ? 'Reading full daily text' : 'Reading scripture';
      await _speak(
        buffer.toString().replaceAll(RegExp(r'\s+'), ' ').trim(),
        dailyText.locale,
        await selectedVoice(dailyText.locale),
      );
    } catch (e) {
      debugPrint('Error starting TTS: $e');
      stateNotifier.value = TtsState.stopped;
      currentSectionNotifier.value = '';
    }
  }

  /// Pauses active speech.
  Future<void> pause() async {
    try {
      await _flutterTts.pause();
      stateNotifier.value = TtsState.paused;
    } catch (e) {
      debugPrint('Error pausing TTS: $e');
    }
  }

  /// Resumes playback or resumes speech.
  Future<void> resume(DailyText dailyText) async {
    if (stateNotifier.value == TtsState.paused) {
      // Some engines require re-calling speak
      await speakDailyText(dailyText);
    }
  }

  /// Stops TTS speech completely.
  Future<void> stop() async {
    try {
      await _flutterTts.stop();
      stateNotifier.value = TtsState.stopped;
      currentSectionNotifier.value = '';
    } catch (e) {
      debugPrint('Error stopping TTS: $e');
    }
  }

  /// Adjusts speech rate (e.g. 0.8x, 1.0x, 1.2x, 1.5x).
  Future<void> setRate(double rate) async {
    speechRateNotifier.value = rate;
    try {
      final adjustedRate = (rate * 0.5).clamp(0.1, 1.0);
      await _flutterTts.setSpeechRate(adjustedRate);
    } catch (_) {}
  }

  void dispose() {
    stop();
    stateNotifier.dispose();
    speechRateNotifier.dispose();
    currentSectionNotifier.dispose();
  }
}
