import 'package:flutter/material.dart';

import '../../features/daily_text/data/daily_text.dart';
import 'daily_text_tts_service.dart';
import 'tts_voice.dart';

/// Lists the phone's voices for [dailyText]'s language. Tapping one plays the
/// scripture with it and keeps it as the reading voice.
Future<void> showVoicePicker(
  BuildContext context,
  DailyTextTtsService tts,
  DailyText dailyText,
) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.7,
      child: _VoicePicker(tts: tts, dailyText: dailyText),
    ),
  );
}

class _VoicePicker extends StatefulWidget {
  const _VoicePicker({required this.tts, required this.dailyText});

  final DailyTextTtsService tts;
  final DailyText dailyText;

  @override
  State<_VoicePicker> createState() => _VoicePickerState();
}

class _VoicePickerState extends State<_VoicePicker> {
  List<TtsVoice>? _voices;
  String? _selectedName;

  String get _locale => widget.dailyText.locale;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final voices = await widget.tts.voicesFor(_locale);
    final selected = await widget.tts.selectedVoice(_locale);
    if (!mounted) return;
    setState(() {
      _voices = voices;
      _selectedName = selected?.name;
    });
  }

  Future<void> _choose(TtsVoice voice) async {
    setState(() => _selectedName = voice.name);
    await widget.tts.chooseVoice(_locale, voice, widget.dailyText.scripture);
  }

  @override
  Widget build(BuildContext context) {
    final voices = _voices;
    if (voices == null) return const Center(child: CircularProgressIndicator());
    if (voices.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Text(
          'No voices found for this language. Install or update "Speech Services '
          'by Google" from the Play Store, then download the language there.',
        ),
      );
    }

    return ListView.builder(
      itemCount: voices.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('Tap a voice to hear it. The most natural ones are first.'),
          );
        }
        final voice = voices[index - 1];
        final isSelected = voice.name == _selectedName;
        return ListTile(
          selected: isSelected,
          title: Text('Voice $index (${voice.locale})'),
          subtitle: Text(voice.needsNetwork ? 'Needs internet' : 'Works offline'),
          trailing: isSelected ? const Icon(Icons.check) : const Icon(Icons.play_arrow),
          onTap: () => _choose(voice),
        );
      },
    );
  }
}
