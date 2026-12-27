import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/daily_text/data/daily_text.dart';
import 'gemini_tts_client.dart';
import 'speech_text.dart';

/// The user's Gemini key and voice, and the readings already made with them.
///
/// Readings are kept on the phone, so each text uses the free daily allowance
/// only once and plays without internet afterwards.
class GeminiReadings {
  GeminiReadings({
    GeminiTtsClient? client,
    FlutterSecureStorage secureStorage = const FlutterSecureStorage(),
    Future<Directory> Function() baseDirectory = getApplicationSupportDirectory,
  })  : _client = client ?? GeminiTtsClient(),
        _secureStorage = secureStorage,
        _baseDirectory = baseDirectory;

  static const _keyName = 'gemini_api_key';
  static const _voicePref = 'gemini_voice';
  static const _keepFor = Duration(days: 30);

  final GeminiTtsClient _client;
  final FlutterSecureStorage _secureStorage;
  final Future<Directory> Function() _baseDirectory;

  Future<String?> _key() async {
    try {
      return await _secureStorage.read(key: _keyName);
    } catch (e) {
      debugPrint('Could not read the Gemini key: $e');
      return null;
    }
  }

  Future<bool> hasKey() async => await _key() != null;

  /// Stores [key] after checking it with Google. Throws a
  /// [GeminiTtsException] if it doesn't work.
  Future<void> saveKey(String key) async {
    await _client.checkKey(key);
    await _secureStorage.write(key: _keyName, value: key);
  }

  Future<void> removeKey() async {
    await selectVoice(null);
    await _secureStorage.delete(key: _keyName);
  }

  /// The AI voice in use, or null when the phone's own voice reads.
  Future<GeminiVoice?> selectedVoice() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload(); // The background task may hold an older copy.
    return GeminiVoice.byName(prefs.getString(_voicePref));
  }

  Future<void> selectVoice(GeminiVoice? voice) async {
    final prefs = await SharedPreferences.getInstance();
    if (voice == null) {
      await prefs.remove(_voicePref);
    } else {
      await prefs.setString(_voicePref, voice.name);
    }
  }

  /// The recording of [text], made now if there isn't one yet. Throws a
  /// [GeminiTtsException] if it can't be made.
  Future<File> reading(String text, GeminiVoice voice) async {
    final folder = Directory('${(await _baseDirectory()).path}/ai_readings');
    await folder.create(recursive: true);
    final id = sha1
        .convert(utf8.encode('${GeminiTtsClient.model}|${voice.name}|$text'))
        .toString();
    for (final extension in const ['mp3', 'wav']) {
      final saved = File('${folder.path}/$id.$extension');
      if (await saved.exists()) return saved;
    }

    final key = await _key();
    if (key == null) throw const GeminiTtsException('Add your Gemini key first');
    final audio = await _client.synthesize(text: text, voice: voice, apiKey: key);

    await _removeOld(folder);
    // Renamed once complete, so an interrupted write is never played.
    final partial = File('${folder.path}/$id.$pid.part');
    await partial.writeAsBytes(audio.bytes, flush: true);
    return partial.rename('${folder.path}/$id.${audio.extension}');
  }

  /// Makes the readings for [days] ahead of time if an AI voice is in use.
  Future<void> prepare(Iterable<DailyText> days) async {
    try {
      final voice = await selectedVoice();
      if (voice == null) return;
      for (final day in days) {
        await reading(SpeechText.forAi(day), voice);
      }
    } catch (e) {
      debugPrint('Could not prepare AI readings: $e');
    }
  }

  static Future<void> _removeOld(Directory folder) async {
    final oldest = DateTime.now().subtract(_keepFor);
    await for (final entry in folder.list()) {
      if (entry is File && (await entry.lastModified()).isBefore(oldest)) {
        await entry.delete();
      }
    }
  }
}
