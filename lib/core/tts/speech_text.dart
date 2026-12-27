import '../../features/daily_text/data/daily_text.dart';

/// Turns printed daily text into something that sounds natural read aloud.
class SpeechText {
  const SpeechText._();

  static final _citation = RegExp(r'\d+:\d+');
  static final _parenthetical = RegExp(r'\s*\(([^()]*)\)');

  /// Everything read aloud for [text]: the date and scripture, plus the
  /// comment if [full].
  static List<String> sections(DailyText text, {bool full = true}) => [
        _tidy(text.dateTitle.isEmpty ? "Today's scripture" : text.dateTitle),
        scripture(text.scripture, locale: text.locale),
        if (full && text.comment.isNotEmpty) comment(text.comment),
      ];

  /// [sections] as one script for the AI voice.
  static String forAi(DailyText text, {bool full = true}) => _script(sections(text, full: full));

  /// Only the scripture, for trying out an AI voice.
  static String sampleForAi(DailyText text) =>
      _script([scripture(text.scripture, locale: text.locale)]);

  /// Angle brackets and pipes are commands to the AI voice, so any in the
  /// text itself are dropped.
  static String _script(List<String> sections) => sections
      .map((s) => s.replaceAll(RegExp('[<>|]'), ''))
      .join(' <short pause> ');

  /// Removes parentheses that only hold scripture citations, which interrupt
  /// the sentence when spoken, and tidies punctuation for the voice.
  static String comment(String text) => _tidy(
        text.replaceAllMapped(
          _parenthetical,
          (m) => _citation.hasMatch(m[1]!) ? '' : m[0]!,
        ),
      );

  /// Reads the theme scripture's citation the way a person would, for example
  /// "Phil. 1:10" as "Philippians 1, verse 10". Only English is expanded.
  static String scripture(String text, {required String locale}) {
    if (locale != 'e') return _tidy(text);
    final expanded = text.replaceAllMapped(
      RegExp(r'((?:[1-3] )?[A-Z][a-z]+)(\.?) (\d+):(\d+)([-–,]?)( ?\d+)?'),
      (m) {
        final printed = m[1]!;
        final number = RegExp(r'^[1-3] ').stringMatch(printed) ?? '';
        final book = printed.substring(number.length);
        final spokenBook = '${_ordinals[number.trim()] ?? ''}${_books[book] ?? book}';
        final last = m[6]?.trim();
        if (last == null) return '$spokenBook ${m[3]}, verse ${m[4]}${m[5]}';
        final joiner = m[5] == ',' ? 'and' : 'to';
        return '$spokenBook ${m[3]}, verses ${m[4]} $joiner $last';
      },
    );
    return _tidy(expanded);
  }

  static String _tidy(String text) => text
      .replaceAll('\u200b', '')
      .replaceAll(RegExp('[—–]'), ', ')
      .replaceAll(RegExp('[“”]'), '"')
      .replaceAll(RegExp('[‘’]'), "'")
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAllMapped(RegExp(r'([.!?]), '), (m) => '${m[1]} ')
      .trim();

  static const _ordinals = {'1': 'First ', '2': 'Second ', '3': 'Third '};

  static const _books = {
    'Gen': 'Genesis', 'Ex': 'Exodus', 'Lev': 'Leviticus', 'Num': 'Numbers',
    'Deut': 'Deuteronomy', 'Josh': 'Joshua', 'Judg': 'Judges',
    'Sam': 'Samuel', 'Ki': 'Kings', 'Chron': 'Chronicles', 'Neh': 'Nehemiah',
    'Ps': 'Psalm', 'Prov': 'Proverbs',
    'Eccl': 'Ecclesiastes', 'Isa': 'Isaiah', 'Jer': 'Jeremiah',
    'Lam': 'Lamentations', 'Ezek': 'Ezekiel', 'Dan': 'Daniel', 'Hos': 'Hosea',
    'Mic': 'Micah', 'Hab': 'Habakkuk', 'Zeph': 'Zephaniah', 'Hag': 'Haggai',
    'Zech': 'Zechariah', 'Mal': 'Malachi', 'Matt': 'Matthew',
    'Rom': 'Romans', 'Cor': 'Corinthians', 'Gal': 'Galatians',
    'Eph': 'Ephesians', 'Phil': 'Philippians', 'Col': 'Colossians',
    'Thess': 'Thessalonians', 'Tim': 'Timothy', 'Philem': 'Philemon',
    'Heb': 'Hebrews', 'Jas': 'James', 'Pet': 'Peter', 'Rev': 'Revelation',
  };
}
