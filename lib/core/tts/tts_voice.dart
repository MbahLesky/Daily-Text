/// A voice installed in the phone's text-to-speech engine.
class TtsVoice {
  const TtsVoice({
    required this.name,
    required this.locale,
    this.quality = '',
    this.needsNetwork = false,
  });

  /// Returns null for entries without a name or locale.
  static TtsVoice? fromMap(Map<dynamic, dynamic> map) {
    final name = map['name'] as String?;
    final locale = map['locale'] as String?;
    if (name == null || locale == null) return null;
    return TtsVoice(
      name: name,
      locale: locale,
      quality: map['quality'] as String? ?? '',
      needsNetwork: map['network_required'] == '1',
    );
  }

  final String name;
  final String locale;
  final String quality;

  /// Google's most natural voices are generated online. They are still free.
  final bool needsNetwork;

  static const _qualityScores = {
    // Android
    'very high': 50,
    'high': 40,
    'normal': 30,
    'low': 20,
    'very low': 10,
    // iOS
    'premium': 50,
    'enhanced': 40,
    'default': 30,
  };

  int get _score => (_qualityScores[quality] ?? 0) + (needsNetwork ? 5 : 0);

  /// Voices from [voices] for [languageTag] (e.g. `en-US`), most natural
  /// first. Voices for the same region come before other accents.
  static List<TtsVoice> rank(List<TtsVoice> voices, String languageTag) {
    final wanted = languageTag.toLowerCase();
    final language = wanted.split('-').first;
    int regionMatch(TtsVoice v) =>
        v.locale.replaceAll('_', '-').toLowerCase() == wanted ? 1 : 0;

    return voices
        .where((v) =>
            v.locale.replaceAll('_', '-').toLowerCase().split('-').first == language)
        .toList()
      ..sort((a, b) {
        final byRegion = regionMatch(b).compareTo(regionMatch(a));
        if (byRegion != 0) return byRegion;
        final byScore = b._score.compareTo(a._score);
        return byScore != 0 ? byScore : a.name.compareTo(b.name);
      });
  }
}
