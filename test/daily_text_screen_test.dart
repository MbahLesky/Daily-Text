import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jw_daily_text_widget/core/home_widget/home_widget_service.dart';
import 'package:jw_daily_text_widget/core/theme/theme_provider.dart';
import 'package:jw_daily_text_widget/features/daily_text/data/daily_text.dart';
import 'package:jw_daily_text_widget/features/daily_text/data/daily_text_cache_manager.dart';
import 'package:jw_daily_text_widget/features/daily_text/data/daily_text_service.dart';
import 'package:jw_daily_text_widget/main.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('opens in the saved language, fills the widget and lists voices',
      (tester) async {
    // Wide, because the nine toolbar buttons overflow on narrower screens.
    tester.view.physicalSize = const Size(2000, 2400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    final widgetData = <String, String>{};
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('home_widget'), (call) async {
      if (call.method == 'saveWidgetData') {
        widgetData[call.arguments['id'] as String] = call.arguments['data'] as String;
      }
      return true;
    });
    messenger.setMockMethodCallHandler(const MethodChannel('flutter_tts'), (call) async {
      if (call.method != 'getVoices') return 1;
      return [
        {'name': 'a', 'locale': 'es-ES', 'quality': 'high', 'network_required': '1'},
        {'name': 'b', 'locale': 'es-ES', 'quality': 'high', 'network_required': '0'},
      ];
    });

    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final spanish = WolLanguage.supportedLanguages.firstWhere((l) => l.locale == 's');
    final cache = DailyTextCacheManager();
    final now = DateTime.now();
    for (var i = 0; i < HomeWidgetService.daysAhead; i++) {
      await cache.save(DailyText(
        scripture: 'Texto $i',
        comment: 'Comentario',
        date: DateTime(now.year, now.month, now.day + i),
        rsconf: spanish.rsconf,
        locale: spanish.locale,
      ));
    }

    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => ThemeProvider(),
      child: DailyTextApp(initialLanguage: spanish),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Texto 0'), findsOneWidget);
    expect(widgetData['scripture'], 'Texto 0');
    expect(widgetData['days'], contains('Texto ${HomeWidgetService.daysAhead - 1}'));

    await tester.tap(find.byTooltip('Listen with TTS'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.tune).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose Voice'));
    await tester.pumpAndSettle();
    expect(find.text('Needs internet'), findsOneWidget);
    await tester.tap(find.text('Works offline'));
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('tts_voice_s'), 'b');
  });
}
