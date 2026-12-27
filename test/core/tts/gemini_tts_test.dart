import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jw_daily_text_widget/core/tts/daily_text_tts_service.dart';
import 'package:jw_daily_text_widget/core/tts/gemini_readings.dart';
import 'package:jw_daily_text_widget/core/tts/gemini_tts_client.dart';
import 'package:jw_daily_text_widget/core/tts/reading_player.dart';
import 'package:jw_daily_text_widget/core/tts/speech_text.dart';
import 'package:jw_daily_text_widget/features/daily_text/data/daily_text.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response audio(List<int> bytes, {String mime = 'audio/mpeg', String finish = 'STOP'}) =>
    http.Response(
      jsonEncode({
        'candidates': [
          {
            'finishReason': finish,
            'content': {
              'parts': [
                {
                  'inlineData': {'mimeType': mime, 'data': base64Encode(bytes)},
                },
              ],
            },
          },
        ],
      }),
      200,
    );

http.Response failure(int code, String message) =>
    http.Response(jsonEncode({'error': {'code': code, 'message': message}}), code);

class FakePlayer implements ReadingPlayer {
  final log = <String>[];
  late void Function() finished;
  late void Function(bool) playingChanged;

  @override
  set onFinished(void Function() callback) => finished = callback;
  @override
  set onPlayingChanged(void Function(bool) callback) => playingChanged = callback;
  @override
  Future<void> open(File file, {required double speed}) async => log.add('open $speed');
  @override
  void play() => log.add('play');
  @override
  Future<void> pause() async => log.add('pause');
  @override
  Future<void> stop() async => log.add('stop');
  @override
  Future<void> setSpeed(double speed) async => log.add('speed $speed');
  @override
  Future<void> dispose() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final voice = GeminiVoice.all.first;
  final text = DailyText(
    scripture: 'Be <kind>.—1 Cor. 13:4.',
    comment: 'Comment. (Eccl. 7:12)',
    date: DateTime(2026, 12, 27),
    dateTitle: 'Sunday, December 27',
  );

  Future<GeminiAudio> synthesize(MockClientHandler handler) => GeminiTtsClient(
        httpClient: MockClient(handler),
      ).synthesize(text: 'Hi', voice: voice, apiKey: 'key');

  Matcher failsWith(String part) => throwsA(
      isA<GeminiTtsException>().having((e) => e.message, 'message', contains(part)));

  group('GeminiTtsClient', () {
    test('sends text, style and voice, with the key only in a header', () async {
      late http.Request sent;
      final result = await synthesize((r) async {
        sent = r;
        return audio([1, 2, 3]);
      });
      expect(result.bytes, [1, 2, 3]);
      expect(result.extension, 'mp3');
      expect(sent.headers['x-goog-api-key'], 'key');
      expect('${sent.url}${sent.body}', isNot(contains('key')));
      final body = jsonDecode(sent.body) as Map;
      expect(body['contents'][0]['parts'][0],
          {'text': 'Hi', 'speechMetadata': {'style': GeminiTtsClient.style}});
    });

    test('asks again for plain audio if MP3 is refused', () async {
      final bodies = <String>[];
      final result = await synthesize((r) async {
        bodies.add(r.body);
        return bodies.length == 1
            ? failure(400, 'Audio response format is not supported')
            : audio([1, 0, 2, 0], mime: 'audio/L16;codec=pcm;rate=16000');
      });
      expect(bodies.last, isNot(contains('AUDIO_MP3')));
      expect(result.extension, 'wav');
      expect(result.bytes.length, 48);
      expect(ascii.decode(result.bytes.sublist(0, 4)), 'RIFF');
      expect(ByteData.sublistView(result.bytes).getUint32(24, Endian.little), 16000);
    });

    test('explains failures and rejects readings that were cut short', () async {
      await expectLater(synthesize((_) async => failure(400, 'API key not valid.')),
          failsWith('API key'));
      await expectLater(synthesize((_) async => failure(429, 'Quota')), failsWith('limit'));
      await expectLater(synthesize((_) async => failure(503, '')), failsWith('busy'));
      await expectLater(
          synthesize((_) async => failure(400, 'User location is not supported')),
          failsWith('country'));
      await expectLater(synthesize((_) => throw const SocketException('x')),
          failsWith('connection'));
      await expectLater(synthesize((_) async => audio([1], finish: 'MAX_TOKENS')),
          failsWith('no audio'));
    });
  });

  test('the AI script has pauses but no stray commands from the text', () {
    expect(
      SpeechText.forAi(text),
      'Sunday, December 27 <short pause> Be kind. First Corinthians 13, verse 4. '
      '<short pause> Comment.',
    );
  });

  group('reading aloud', () {
    late Directory folder;
    late int requests;
    late MockClientHandler respond;
    late GeminiReadings readings;
    late FakePlayer player;
    late DailyTextTtsService tts;
    late List<String> phoneCalls;
    const channel = MethodChannel('flutter_tts');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      folder = await Directory.systemTemp.createTemp('readings');
      requests = 0;
      respond = (_) async => audio([1]);
      phoneCalls = [];
      messenger.setMockMethodCallHandler(channel, (call) async {
        phoneCalls.add(call.method);
        return call.method == 'getVoices' ? <Object>[] : 1;
      });
      readings = GeminiReadings(
        client: GeminiTtsClient(httpClient: MockClient((r) {
          if (r.method == 'POST') requests++;
          return respond(r);
        })),
        baseDirectory: () async => folder,
      );
      player = FakePlayer();
      tts = DailyTextTtsService(aiReadings: readings, createPlayer: () => player);
      await readings.saveKey('key');
      await readings.selectVoice(voice);
    });
    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      return folder.delete(recursive: true);
    });

    test('makes each reading once, then pauses, resumes and finishes', () async {
      await tts.speakDailyText(text);
      expect(tts.stateNotifier.value, TtsState.playing);
      await tts.pause();
      expect(tts.stateNotifier.value, TtsState.paused);
      await tts.resume(text);
      player.finished();
      expect(tts.stateNotifier.value, TtsState.stopped);
      expect(player.log, ['open 1.0', 'play', 'pause', 'play', 'stop']);

      respond = (_) => throw const SocketException('offline');
      await tts.speakDailyText(text);
      expect(tts.stateNotifier.value, TtsState.playing);
      expect(requests, 1);
      expect(phoneCalls, isNot(contains('speak')));
    });

    test('uses the phone voice when Gemini fails', () async {
      respond = (_) async => failure(429, 'Quota');
      await tts.speakDailyText(text);
      expect(phoneCalls, contains('speak'));
      expect(player.log, isEmpty);
      expect(tts.currentSectionNotifier.value, contains('limit'));
    });

    test('stopping while it loads keeps the reading but does not play it', () async {
      final answer = Completer<http.Response>();
      respond = (_) => answer.future;
      final speaking = tts.speakDailyText(text);
      while (requests == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(tts.stateNotifier.value, TtsState.loading);
      await tts.stop();
      answer.complete(audio([1]));
      await speaking;
      expect(tts.stateNotifier.value, TtsState.stopped);
      expect(player.log, isEmpty);
      expect(phoneCalls, isNot(contains('speak')));
      await tts.speakDailyText(text);
      expect(requests, 1);
    });

    test('a late stop signal from the phone voice does not hide the reading', () async {
      await tts.speakDailyText(text);
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(const MethodCall('speak.onCancel', true)),
        (_) {},
      );
      expect(tts.stateNotifier.value, TtsState.playing);
    });

    test('prepares days ahead only when an AI voice is chosen', () async {
      await readings.prepare([text]);
      await tts.speakDailyText(text);
      expect(requests, 1);
      await readings.removeKey();
      await readings.prepare([text]);
      expect(requests, 1);
      expect(await readings.selectedVoice(), isNull);
      expect(await readings.hasKey(), isFalse);
    });

    test('does not keep a key Google refuses', () async {
      await readings.removeKey();
      respond = (_) async => failure(400, 'API key not valid.');
      await expectLater(readings.saveKey('bad'), failsWith('API key'));
      expect(await readings.hasKey(), isFalse);
    });

    test('deletes readings older than a month', () async {
      final old = File('${folder.path}/ai_readings/old.mp3');
      await old.create(recursive: true);
      await old.setLastModified(DateTime.now().subtract(const Duration(days: 40)));
      await readings.reading('New', voice);
      expect(await old.exists(), isFalse);
    });
  });
}
