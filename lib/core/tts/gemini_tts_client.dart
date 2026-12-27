import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// A prebuilt Gemini voice. All of them speak every supported language.
class GeminiVoice {
  const GeminiVoice(this.name, this.description);

  final String name;
  final String description;

  /// The calmer voices, which suit reading Scripture.
  static const all = [
    GeminiVoice('Sulafat', 'Warm'),
    GeminiVoice('Vindemiatrix', 'Gentle'),
    GeminiVoice('Achernar', 'Soft'),
    GeminiVoice('Achird', 'Friendly'),
    GeminiVoice('Gacrux', 'Mature'),
    GeminiVoice('Algieba', 'Smooth'),
    GeminiVoice('Schedar', 'Even'),
    GeminiVoice('Charon', 'Informative'),
  ];

  static GeminiVoice? byName(String? name) =>
      all.where((v) => v.name == name).firstOrNull;
}

/// A failure with a [message] that can be shown to the user as is.
class GeminiTtsException implements Exception {
  const GeminiTtsException(this.message);

  final String message;

  @override
  String toString() => message;
}

class GeminiAudio {
  const GeminiAudio(this.bytes, this.extension);

  final Uint8List bytes;
  final String extension;
}

/// Turns text into natural speech with Google's Gemini API.
class GeminiTtsClient {
  GeminiTtsClient({http.Client? httpClient}) : _http = httpClient ?? http.Client();

  static const model = 'gemini-3.8-flash-tts';
  static const style = 'A warm, calm person reading Scripture aloud to a close '
      'friend: natural, unhurried and sincere, with gentle pauses.';

  static final _url = Uri.parse(
      'https://generativelanguage.googleapis.com/v1beta/models/$model');

  final http.Client _http;

  /// Throws a [GeminiTtsException] if [apiKey] can't be used. This doesn't
  /// count towards the daily number of readings.
  Future<void> checkKey(String apiKey) async {
    final response = await _send(
      () => _http.get(_url, headers: _headers(apiKey)),
      const Duration(seconds: 20),
    );
    if (response.statusCode != 200) throw _failure(response);
  }

  Future<GeminiAudio> synthesize({
    required String text,
    required GeminiVoice voice,
    required String apiKey,
  }) async {
    var response = await _generate(text, voice, apiKey, compressed: true);
    if (response.statusCode == 400 && _mentionsAudioFormat(response)) {
      response = await _generate(text, voice, apiKey, compressed: false);
    }
    if (response.statusCode != 200) throw _failure(response);
    return _parse(response);
  }

  Future<http.Response> _generate(
    String text,
    GeminiVoice voice,
    String apiKey, {
    required bool compressed,
  }) {
    final body = jsonEncode({
      'contents': [
        {
          'role': 'user',
          'parts': [
            {
              'text': text,
              'speechMetadata': {'style': style},
            },
          ],
        },
      ],
      'generationConfig': {
        'responseModalities': ['AUDIO'],
        if (compressed)
          'responseFormat': {
            'audio': {'mimeType': 'AUDIO_MP3', 'bitRate': 64000},
          },
        'speechConfig': {
          'voiceConfig': {
            'prebuiltVoiceConfig': {'voiceName': voice.name},
          },
        },
      },
    });
    return _send(
      () => _http.post(
        _url.replace(path: '${_url.path}:generateContent'),
        headers: _headers(apiKey),
        body: body,
      ),
      const Duration(minutes: 3),
    );
  }

  static Map<String, String> _headers(String apiKey) =>
      {'x-goog-api-key': apiKey, 'Content-Type': 'application/json'};

  static Future<http.Response> _send(
    Future<http.Response> Function() request,
    Duration timeout,
  ) async {
    try {
      return await request().timeout(timeout);
    } on TimeoutException {
      throw const GeminiTtsException('The AI voice took too long to answer');
    } catch (_) {
      throw const GeminiTtsException('No connection to the AI voice');
    }
  }

  static Map<String, dynamic> _error(http.Response response) {
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return body['error'] as Map<String, dynamic>? ?? const {};
    } catch (_) {
      return const {};
    }
  }

  static bool _mentionsAudioFormat(http.Response response) =>
      RegExp('format|mime|bit.?rate', caseSensitive: false)
          .hasMatch('${_error(response)['message']}');

  static GeminiTtsException _failure(http.Response response) {
    final message = '${_error(response)['message'] ?? ''}';
    final lower = message.toLowerCase();
    if (lower.contains('location')) {
      return const GeminiTtsException('Google does not offer this in your country');
    }
    if (lower.contains('api key') ||
        response.statusCode == 401 ||
        response.statusCode == 403) {
      return const GeminiTtsException('Google did not accept the API key');
    }
    return switch (response.statusCode) {
      429 => const GeminiTtsException('Free AI voice limit reached for now'),
      >= 500 => const GeminiTtsException('The AI voice is busy right now'),
      _ => GeminiTtsException('AI voice error ${response.statusCode}: $message'),
    };
  }

  static GeminiAudio _parse(http.Response response) {
    const noAudio = GeminiTtsException('The AI voice returned no audio');
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final candidate = (body['candidates'] as List).first as Map<String, dynamic>;
      // Anything but STOP means the reading was cut short.
      if ((candidate['finishReason'] ?? 'STOP') != 'STOP') throw noAudio;

      final parts = (candidate['content'] as Map)['parts'] as List;
      final blobs = [
        for (final part in parts)
          if ((part as Map)['inlineData'] case final Map blob) blob,
      ];
      final bytes = BytesBuilder();
      for (final blob in blobs) {
        bytes.add(base64Decode(blob['data'] as String));
      }
      if (bytes.isEmpty) throw noAudio;
      return _wrap(bytes.takeBytes(), '${blobs.first['mimeType']}'.toLowerCase());
    } on GeminiTtsException {
      rethrow;
    } catch (_) {
      throw noAudio;
    }
  }

  static GeminiAudio _wrap(Uint8List bytes, String mimeType) {
    if (bytes.length > 4 && ascii.decode(bytes.sublist(0, 4), allowInvalid: true) == 'RIFF') {
      return GeminiAudio(bytes, 'wav');
    }
    if (mimeType.contains('l16') || mimeType.contains('pcm')) {
      final rate = RegExp(r'rate=(\d+)').firstMatch(mimeType)?[1];
      return GeminiAudio(_addWavHeader(bytes, int.parse(rate ?? '24000')), 'wav');
    }
    return GeminiAudio(bytes, 'mp3');
  }

  /// Players can't open raw 16-bit mono samples without this header.
  static Uint8List _addWavHeader(Uint8List pcm, int sampleRate) {
    final header = ByteData(44);
    void tag(int offset, String value) {
      for (var i = 0; i < 4; i++) {
        header.setUint8(offset + i, value.codeUnitAt(i));
      }
    }

    tag(0, 'RIFF');
    header.setUint32(4, 36 + pcm.length, Endian.little);
    tag(8, 'WAVE');
    tag(12, 'fmt ');
    header.setUint32(16, 16, Endian.little);
    header.setUint16(20, 1, Endian.little);
    header.setUint16(22, 1, Endian.little);
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, sampleRate * 2, Endian.little);
    header.setUint16(32, 2, Endian.little);
    header.setUint16(34, 16, Endian.little);
    tag(36, 'data');
    header.setUint32(40, pcm.length, Endian.little);
    return (BytesBuilder()
          ..add(header.buffer.asUint8List())
          ..add(pcm))
        .takeBytes();
  }
}
