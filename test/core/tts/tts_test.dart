import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jw_daily_text_widget/core/tts/daily_text_tts_service.dart';
import 'package:jw_daily_text_widget/core/tts/speech_text.dart';
import 'package:jw_daily_text_widget/core/tts/tts_voice.dart';
import 'package:jw_daily_text_widget/features/daily_text/data/daily_text.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SpeechText', () {
    test('expands the scripture citation in English', () {
      expect(
        SpeechText.scripture('Make sure of the more important things.\u200b—Phil. 1:10.',
            locale: 'e'),
        'Make sure of the more important things. Philippians 1, verse 10.',
      );
      expect(SpeechText.scripture('Be kind.—1 Cor. 13:4-7.', locale: 'e'),
          'Be kind. First Corinthians 13, verses 4 to 7.');
      expect(SpeechText.scripture('Pray.—Ps. 65:2, 3.', locale: 'e'),
          'Pray. Psalm 65, verses 2 and 3.');
    });

    test('leaves other languages citations alone', () {
      expect(SpeechText.scripture('Texto.—Filip. 1:10.', locale: 's'),
          'Texto. Filip. 1:10.');
    });

    test('drops citation parentheses but keeps ordinary ones', () {
      expect(
        SpeechText.comment('Provide for family. (Eccl. 7:12; 1 Tim. 5:8) Next (as we know) step.'),
        'Provide for family. Next (as we know) step.',
      );
    });
  });

  test('ranks same region and most natural voices first', () {
    const voices = [
      TtsVoice(name: 'gb', locale: 'en-GB', quality: 'very high', needsNetwork: true),
      TtsVoice(name: 'local', locale: 'en-US', quality: 'high'),
      TtsVoice(name: 'net', locale: 'en-US', quality: 'high', needsNetwork: true),
      TtsVoice(name: 'fr', locale: 'fr-FR', quality: 'very high'),
    ];
    expect(TtsVoice.rank(voices, 'en-US').map((v) => v.name), ['net', 'local', 'gb']);
  });

  group('DailyTextTtsService', () {
    const channel = MethodChannel('flutter_tts');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late List<MethodCall> calls;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      calls = [];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'getVoices') {
          return [
            {'name': 'offline', 'locale': 'en-US', 'quality': 'high', 'network_required': '0'},
            {'name': 'online', 'locale': 'en-US', 'quality': 'high', 'network_required': '1'},
          ];
        }
        return 1;
      });
    });
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final text = DailyText(scripture: 'S', comment: 'C', date: DateTime(2026, 12, 24));
    List<String> voicesUsed() => [
          for (final c in calls)
            if (c.method == 'setVoice') (c.arguments as Map)['name'] as String,
        ];

    test('uses the most natural voice, then an offline one if it fails', () async {
      final tts = DailyTextTtsService();
      await tts.speakDailyText(text);
      expect(voicesUsed(), ['online']);

      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(const MethodCall('speak.onError', 'network')),
        (_) {},
      );
      await pumpEventQueue();
      expect(voicesUsed(), ['online', 'offline']);
      expect(tts.stateNotifier.value, TtsState.playing);
    });

    test('remembers the chosen voice', () async {
      final tts = DailyTextTtsService();
      final offline = (await tts.voicesFor('e')).last;
      await tts.chooseVoice('e', offline, 'Sample');
      calls.clear();
      await DailyTextTtsService().speakDailyText(text);
      expect(voicesUsed(), ['offline']);
    });
  });
}
