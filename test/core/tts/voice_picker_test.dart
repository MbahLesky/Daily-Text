import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jw_daily_text_widget/core/tts/daily_text_tts_service.dart';
import 'package:jw_daily_text_widget/core/tts/gemini_readings.dart';
import 'package:jw_daily_text_widget/core/tts/gemini_tts_client.dart';
import 'package:jw_daily_text_widget/core/tts/voice_picker.dart';
import 'package:jw_daily_text_widget/features/daily_text/data/daily_text.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('adds a key, shows why a voice failed and goes back to the phone',
      (tester) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flutter_tts'),
      (call) async => call.method == 'getVoices'
          ? [
              {'name': 'phone', 'locale': 'en-US', 'quality': 'high', 'network_required': '0'},
            ]
          : 1,
    );
    final folder = Directory.systemTemp.createTempSync('picker');
    addTearDown(() => folder.deleteSync(recursive: true));

    final tts = DailyTextTtsService(
      aiReadings: GeminiReadings(
        baseDirectory: () async => folder,
        client: GeminiTtsClient(httpClient: MockClient((r) async {
          if (r.headers['x-goog-api-key'] != 'good') {
            return http.Response('{"error":{"message":"API key not valid."}}', 400);
          }
          return http.Response('{}', r.method == 'GET' ? 200 : 429);
        })),
      ),
    );
    final text = DailyText(scripture: 'S', comment: 'C', date: DateTime(2026, 12, 27));
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showVoicePicker(context, tts, text),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Set up AI voices'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'bad');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Google did not accept the API key'), findsOneWidget);
    await tester.enterText(find.byType(TextField), ' good\n');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);

    // Real time, because saved readings are looked up on disk.
    await tester.runAsync(() async {
      await tester.tap(find.text('Sulafat'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    expect(find.text('Free AI voice limit reached for now'), findsOneWidget);
    expect((await tts.aiReadings.selectedVoice())?.name, 'Sulafat');

    await tester.scrollUntilVisible(find.text('Works offline'), 200,
        scrollable: find.byType(Scrollable).last);
    await tester.tap(find.text('Works offline'));
    await tester.pumpAndSettle();
    expect(await tts.aiReadings.selectedVoice(), isNull);
  });
}
