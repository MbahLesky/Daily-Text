import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';
import 'package:intl/intl.dart';

import '../../features/daily_text/data/daily_text.dart';
import '../../features/daily_text/data/daily_text_cache_manager.dart';

/// Writes the daily text into the shared storage the native Android widget
/// reads from, then asks the OS to redraw it.
class HomeWidgetService {
  const HomeWidgetService._();

  /// How many days, starting today, are kept ready for the widget so it can
  /// change over at midnight without a network connection.
  static const daysAhead = 14;

  /// Storage key read by `DailyTextWidgetProvider.kt`.
  static const _daysKey = 'days';

  static const _androidWidgetProviderName = 'DailyTextWidgetProvider';
  static const _iOSWidgetName = 'DailyTextWidget';
  static const _iOSAppGroupId = 'group.com.lespadev.jwdailytextwidget';

  /// Initializes App Group ID configuration for iOS widget support.
  static Future<void> initialize() async {
    if (kIsWeb) return;
    try {
      await HomeWidget.setAppGroupId(_iOSAppGroupId);
    } catch (e) {
      debugPrint('HomeWidgetService: Failed to configure iOS App Group: $e');
    }
  }

  /// Encodes [days] as a JSON object keyed by `yyyy-MM-dd`. The native widget
  /// looks up the current date in it each time it redraws.
  static String encodeDays(List<DailyText> days) => jsonEncode({
        for (final day in days)
          DailyTextCacheManager.formatDateKey(day.date): {
            ...day.toWidgetData(),
            'dateTitle': _displayDate(day),
          },
      });

  /// Hands [days] to the native widget and asks it to redraw.
  /// Safely handles web or unsupported platforms.
  static Future<void> updateWidget(List<DailyText> days) async {
    if (kIsWeb || days.isEmpty) return;

    try {
      // Ensure App Group ID is set on iOS
      await HomeWidget.setAppGroupId(_iOSAppGroupId);
      await HomeWidget.saveWidgetData<String>(_daysKey, encodeDays(days));

      // The iOS widget stub still reads a single day from these flat keys.
      final todayKey = DailyTextCacheManager.formatDateKey(DateTime.now());
      for (final day in days) {
        if (DailyTextCacheManager.formatDateKey(day.date) != todayKey) continue;
        for (final entry in day.toWidgetData().entries) {
          await HomeWidget.saveWidgetData<String>(entry.key, entry.value);
        }
        await HomeWidget.saveWidgetData<String>('dateTitle', _displayDate(day));
      }

      await HomeWidget.updateWidget(
        androidName: _androidWidgetProviderName,
        iOSName: _iOSWidgetName,
      );
    } catch (e) {
      debugPrint('HomeWidgetService: Failed to update native widget: $e');
    }
  }

  static String _displayDate(DailyText day) => day.dateTitle.isNotEmpty
      ? day.dateTitle
      : DateFormat('EEEE, MMMM d').format(day.date);
}
