import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/daily_text/data/daily_text.dart';
import 'gemini_readings.dart';
import 'gemini_tts_client.dart';
import 'reading_player.dart';
import 'speech_text.dart';
import 'tts_voice.dart';

enum TtsState { stopped, loading, playing, paused }

/// Service managing Text-to-Speech playback for the JW daily scripture and commentary.
class DailyTextTtsService {
  DailyTextTtsService({
    GeminiReadings? aiReadings,
    ReadingPlayer Function() createPlayer = JustAudioReadingPlayer.new,
  })  : aiReadings = aiReadings ?? GeminiReadings(),
        _createPlayer = createPlayer {
    _initTts();
  }

  /// The optional Gemini voice. The phone's voice reads when it can't.
  final GeminiReadings aiReadings;

  final ReadingPlayer Function() _createPlayer;
  ReadingPlayer? _player;
  bool _playingRecording = false;

  /// The phone's engine reports late that it stopped, which says nothing
  /// about a recording that has taken over since.
  bool get _usingRecording =>
      _playingRecording || stateNotifier.value == TtsState.loading;

  /// Changes whenever reading starts or stops, so a recording that arrives
  /// after the user moved on isn't played.
  int _session = 0;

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
      if (_usingRecording) return;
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
      if (_usingRecording) return;
      stateNotifier.value = TtsState.stopped;
      currentSectionNotifier.value = '';
    });

    _flutterTts.setErrorHandler((msg) {
      debugPrint('TTS Error: $msg');
      if (_usingRecording) return;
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
    await aiReadings.selectVoice(null);
    await stop();
    await _speak(SpeechText.scripture(sample, locale: locale), locale, voice);
  }

  /// Remembers the AI [voice] and plays [sample]'s scripture with it. Returns
  /// why it couldn't be played, or null if all went well.
  Future<String?> chooseAiVoice(GeminiVoice voice, DailyText sample) async {
    await aiReadings.selectVoice(voice);
    await stop();
    try {
      await _playRecording(SpeechText.sampleForAi(sample), voice, 'Trying ${voice.name}');
      return null;
    } catch (e) {
      debugPrint('Could not play the AI voice: $e');
      _finished();
      return _reason(e);
    }
  }

  static String _reason(Object error) =>
      error is GeminiTtsException ? error.message : 'Could not play the AI voice';

  /// Gets the recording of [script], making it if needed, and plays it unless
  /// reading was stopped in the meantime.
  Future<void> _playRecording(String script, GeminiVoice voice, String section) async {
    final session = _session;
    currentSectionNotifier.value = 'The first time can take a minute';
    stateNotifier.value = TtsState.loading;
    try {
      final file = await aiReadings.reading(script, voice);
      if (session != _session) return;
      final player = _player ??= _createPlayer()
        ..onFinished = _onRecordingFinished
        ..onPlayingChanged = _onRecordingPlayingChanged;
      try {
        await player.open(file, speed: speechRateNotifier.value);
      } catch (_) {
        // Unplayable, so make it again next time.
        if (session == _session) await file.delete();
        rethrow;
      }
      if (session != _session) return;
      _playingRecording = true;
      currentSectionNotifier.value = section;
      stateNotifier.value = TtsState.playing;
      player.play();
    } catch (_) {
      if (session == _session) rethrow;
    }
  }

  void _onRecordingFinished() {
    if (!_playingRecording) return;
    _finished();
    _player?.stop();
  }

  void _onRecordingPlayingChanged(bool playing) {
    if (!_playingRecording) return;
    stateNotifier.value = playing ? TtsState.playing : TtsState.paused;
  }

  void _finished() {
    _playingRecording = false;
    stateNotifier.value = TtsState.stopped;
    currentSectionNotifier.value = '';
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

      final session = _session;
      var section = full ? 'Reading full daily text' : 'Reading scripture';
      final aiVoice = await aiReadings.selectedVoice();
      if (session != _session) return;
      if (aiVoice != null) {
        try {
          await _playRecording(
            SpeechText.forAi(dailyText, full: full),
            aiVoice,
            '$section with ${aiVoice.name}',
          );
          return;
        } catch (e) {
          debugPrint('Using the phone voice instead of AI: $e');
          section = '${_reason(e)}. Using phone voice';
        }
      }

      final voice = await selectedVoice(dailyText.locale);
      if (session != _session) return;
      currentSectionNotifier.value = section;
      await _speak(
        SpeechText.sections(dailyText, full: full).join(' . '),
        dailyText.locale,
        voice,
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
      if (_playingRecording) {
        await _player?.pause();
        stateNotifier.value = TtsState.paused;
        return;
      }
      await _flutterTts.pause();
      stateNotifier.value = TtsState.paused;
    } catch (e) {
      debugPrint('Error pausing TTS: $e');
    }
  }

  /// Resumes playback or resumes speech.
  Future<void> resume(DailyText dailyText) async {
    if (stateNotifier.value == TtsState.paused) {
      if (_playingRecording) {
        _player?.play();
        stateNotifier.value = TtsState.playing;
        return;
      }
      // Some engines require re-calling speak
      await speakDailyText(dailyText);
    }
  }

  /// Stops TTS speech completely.
  Future<void> stop() async {
    _session++;
    final wasRecording = _playingRecording;
    _playingRecording = false;
    try {
      if (wasRecording) await _player?.stop();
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
      await _player?.setSpeed(rate);
      final adjustedRate = (rate * 0.5).clamp(0.1, 1.0);
      await _flutterTts.setSpeechRate(adjustedRate);
    } catch (_) {}
  }

  void dispose() {
    stop();
    _player?.dispose();
    stateNotifier.dispose();
    speechRateNotifier.dispose();
    currentSectionNotifier.dispose();
  }
}
