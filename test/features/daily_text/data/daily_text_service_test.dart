import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jw_daily_text_widget/core/home_widget/background_worker.dart';
import 'package:jw_daily_text_widget/core/home_widget/home_widget_service.dart';
import 'package:jw_daily_text_widget/features/daily_text/data/daily_text.dart';
import 'package:jw_daily_text_widget/features/daily_text/data/daily_text_cache_manager.dart';
import 'package:jw_daily_text_widget/features/daily_text/data/daily_text_service.dart';
import 'package:jw_daily_text_widget/features/daily_text/data/language_preference.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _wolResponse(http.Request request) => http.Response(
      jsonEncode({
        'items': [
          {'content': '<p>Text for ${request.url.path}</p><p>Comment</p>'},
        ],
      }),
      200,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  DailyText sample(DateTime date, {String rsconf = '1', String locale = 'e'}) =>
      DailyText(
        scripture: 'Cached $locale',
        comment: 'C',
        date: date,
        rsconf: rsconf,
        locale: locale,
      );

  final offline = MockClient((_) async => throw http.ClientException('offline'));

  group('DailyTextService', () {
    test('never substitutes another day or language when offline', () async {
      final cache = DailyTextCacheManager();
      await cache.save(sample(DateTime(2026, 12, 23)));
      await cache.save(sample(DateTime(2026, 12, 24), rsconf: '4', locale: 's'));

      await expectLater(
        DailyTextService(cacheManager: cache, httpClient: offline)
            .fetchDailyText(date: DateTime(2026, 12, 24)),
        throwsA(isA<DailyTextException>()),
      );
    });

    test('a failed refresh still returns the cached copy of the same day', () async {
      final cache = DailyTextCacheManager();
      await cache.save(sample(DateTime(2026, 12, 24)));

      final result = await DailyTextService(cacheManager: cache, httpClient: offline)
          .fetchDailyText(date: DateTime(2026, 12, 24), forceRefresh: true);
      expect(result.scripture, 'Cached e');
    });

    test('prefetch covers consecutive days across a year end', () async {
      final service = DailyTextService(
        httpClient: MockClient((r) async => _wolResponse(r)),
      );
      final start = DateTime(2026, 12, 30, 23, 30);

      expect(await service.prefetchDays(startDate: start, count: 4), 4);
      final days = await service.getCachedDays(startDate: start, count: 4);
      expect(days.map((d) => DailyTextCacheManager.formatDateKey(d.date)),
          ['2026-12-30', '2026-12-31', '2027-01-01', '2027-01-02']);
    });

    test('prefetch stops at the first failure', () async {
      final requested = <String>{};
      final service = DailyTextService(
        httpClient: MockClient((r) async {
          requested.add(r.url.path);
          return http.Response('', 404);
        }),
      );
      expect(await service.prefetchDays(startDate: DateTime(2026, 12, 24), count: 5), 0);
      expect(requested, hasLength(1));
    });
  });

  group('LanguagePreference', () {
    test('defaults to English and remembers a choice', () async {
      expect((await LanguagePreference.load()).locale, 'e');
      final russian = WolLanguage.supportedLanguages.firstWhere((l) => l.locale == 'u');
      await LanguagePreference.save(russian);
      final loaded = await LanguagePreference.load();
      expect(loaded.locale, 'u');
      expect(loaded.rsconf, '2');
    });
  });

  group('widget data', () {
    test('encodes each day under its own date', () {
      final json = jsonDecode(HomeWidgetService.encodeDays([
        sample(DateTime(2026, 12, 31)),
        sample(DateTime(2027, 1, 1)),
      ])) as Map<String, dynamic>;

      expect(json.keys, ['2026-12-31', '2027-01-01']);
      expect(json['2027-01-01']['scripture'], 'Cached e');
      expect(json['2027-01-01']['dateTitle'], 'Friday, January 1');
      expect(json['2027-01-01']['webUri'], endsWith('/2027/1/1'));
    });

    test('background refresh caches the coming days and reports success', () async {
      final service = DailyTextService(
        rsconf: '4',
        locale: 's',
        httpClient: MockClient((r) async => _wolResponse(r)),
      );
      expect(await refreshWidgetInBackground(service: service), isTrue);
      expect(await service.cacheManager.getCachedCount(rsconf: '4', locale: 's'),
          HomeWidgetService.daysAhead);
    });

    test('background refresh asks for a retry when today is missing', () async {
      final service = DailyTextService(httpClient: offline);
      expect(await refreshWidgetInBackground(service: service), isFalse);
    });
  });
}
