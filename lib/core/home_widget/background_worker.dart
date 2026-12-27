import 'package:flutter/foundation.dart';
import 'package:workmanager/workmanager.dart';

import '../../features/daily_text/data/daily_text_service.dart';
import '../../features/daily_text/data/language_preference.dart';
import '../tts/gemini_readings.dart';
import 'home_widget_service.dart';

/// Identifier for the periodic background refresh task.
const dailyTextRefreshTask = 'dailyTextRefreshTask';

/// Entry point Workmanager invokes in a background isolate. Must stay a
/// top-level function annotated with `vm:entry-point` or Android will fail
/// to find it after the app is killed.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, _) async {
    if (task != dailyTextRefreshTask) return true;
    return refreshWidgetInBackground();
  });
}

/// Downloads any missing upcoming days in the user's language and hands them
/// to the widget. Returns false, so Workmanager retries, if today's text is
/// still missing.
Future<bool> refreshWidgetInBackground({DailyTextService? service}) async {
  try {
    final language = await LanguagePreference.load();
    final activeService = service ??
        DailyTextService(rsconf: language.rsconf, locale: language.locale);

    await activeService.prefetchDays(
      startDate: DateTime.now(),
      count: HomeWidgetService.daysAhead,
    );
    final days = await activeService.getCachedDays(
      startDate: DateTime.now(),
      count: HomeWidgetService.daysAhead,
    );
    await HomeWidgetService.updateWidget(days);
    // Today and tomorrow, so listening starts at once and works offline.
    await GeminiReadings().prepare(days.take(2));

    return await activeService.cacheManager.hasCache(
      DateTime.now(),
      rsconf: activeService.rsconf,
      locale: activeService.locale,
    );
  } catch (e) {
    debugPrint('Background widget refresh failed: $e');
    return false;
  }
}
