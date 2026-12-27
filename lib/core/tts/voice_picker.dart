import 'package:flutter/material.dart';

import '../../features/daily_text/data/daily_text.dart';
import 'daily_text_tts_service.dart';
import 'gemini_tts_client.dart';
import 'tts_voice.dart';

/// Lists the AI voices and the phone's voices for [dailyText]'s language.
/// Tapping one plays the scripture with it and keeps it as the reading voice.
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
  GeminiVoice? _aiVoice;
  bool _hasKey = false;
  String? _aiError;

  String get _locale => widget.dailyText.locale;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final voices = await widget.tts.voicesFor(_locale);
    final selected = await widget.tts.selectedVoice(_locale);
    final hasKey = await widget.tts.aiReadings.hasKey();
    final aiVoice = await widget.tts.aiReadings.selectedVoice();
    if (!mounted) return;
    setState(() {
      _voices = voices;
      _selectedName = selected?.name;
      _hasKey = hasKey;
      _aiVoice = aiVoice;
    });
  }

  Future<void> _choose(TtsVoice voice) async {
    setState(() {
      _selectedName = voice.name;
      _aiVoice = null;
      _aiError = null;
    });
    await widget.tts.chooseVoice(_locale, voice, widget.dailyText.scripture);
  }

  Future<void> _chooseAi(GeminiVoice voice) async {
    setState(() {
      _aiVoice = voice;
      _aiError = null;
    });
    final error = await widget.tts.chooseAiVoice(voice, widget.dailyText);
    if (mounted && _aiVoice == voice) setState(() => _aiError = error);
  }

  Future<void> _addKey() async {
    final added = await showDialog<bool>(
      context: context,
      builder: (_) => _KeyDialog(save: widget.tts.aiReadings.saveKey),
    );
    if (added == true && mounted) setState(() => _hasKey = true);
  }

  Future<void> _removeKey() async {
    await widget.tts.stop();
    await widget.tts.aiReadings.removeKey();
    if (!mounted) return;
    setState(() {
      _hasKey = false;
      _aiVoice = null;
      _aiError = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final voices = _voices;
    if (voices == null) return const Center(child: CircularProgressIndicator());

    return ListView(
      children: [
        ..._aiSection(context),
        const Divider(),
        const _Heading('Phone voices', 'Tap one to hear it. The most natural are first.'),
        if (voices.isEmpty)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'No voices found for this language. Install or update "Speech Services '
              'by Google" from the Play Store, then download the language there.',
            ),
          ),
        for (final (index, voice) in voices.indexed)
          _voiceTile(
            title: 'Voice ${index + 1} (${voice.locale})',
            subtitle: voice.needsNetwork ? 'Needs internet' : 'Works offline',
            selected: _aiVoice == null && voice.name == _selectedName,
            onTap: () => _choose(voice),
          ),
      ],
    );
  }

  List<Widget> _aiSection(BuildContext context) {
    if (!_hasKey) {
      return [
        const _Heading('AI voices', 'The most human sounding, from Google Gemini.'),
        ListTile(
          leading: const Icon(Icons.auto_awesome),
          title: const Text('Set up AI voices'),
          subtitle: const Text('Needs a free key from Google AI Studio'),
          onTap: _addKey,
        ),
      ];
    }
    return [
      const _Heading(
        'AI voices',
        'Tap one to hear it. Each new voice you try uses one of the few free '
            'readings Google allows per day.',
      ),
      if (_aiError case final error?)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Text(error, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ),
      for (final voice in GeminiVoice.all)
        ValueListenableBuilder<TtsState>(
          valueListenable: widget.tts.stateNotifier,
          builder: (context, state, _) => _voiceTile(
            title: voice.name,
            subtitle: voice.description,
            selected: voice == _aiVoice,
            loading: voice == _aiVoice && state == TtsState.loading,
            onTap: () => _chooseAi(voice),
          ),
        ),
      ListTile(
        leading: const Icon(Icons.key_off),
        title: const Text('Remove Gemini key'),
        onTap: _removeKey,
      ),
    ];
  }

  Widget _voiceTile({
    required String title,
    required String subtitle,
    required bool selected,
    required VoidCallback onTap,
    bool loading = false,
  }) {
    return ListTile(
      selected: selected,
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: loading
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(selected ? Icons.check : Icons.play_arrow),
      onTap: loading ? null : onTap,
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.title, this.subtitle);

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}

/// Asks for a Gemini key and only closes once [save] accepts it.
class _KeyDialog extends StatefulWidget {
  const _KeyDialog({required this.save});

  final Future<void> Function(String key) save;

  @override
  State<_KeyDialog> createState() => _KeyDialogState();
}

class _KeyDialogState extends State<_KeyDialog> {
  final _controller = TextEditingController();
  bool _checking = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final key = _controller.text.replaceAll(RegExp(r'\s'), '');
    if (key.isEmpty) return;
    setState(() {
      _checking = true;
      _error = null;
    });
    String? error;
    try {
      await widget.save(key);
    } on GeminiTtsException catch (e) {
      error = e.message;
    } catch (_) {
      error = 'Could not save the key on this phone';
    }
    if (!mounted) return;
    if (error == null) {
      Navigator.pop(context, true);
    } else {
      setState(() {
        _checking = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Set up AI voices'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SelectableText(
            '1. Open aistudio.google.com/apikey and sign in.\n'
            '2. Create an API key and copy it. Leave billing off to keep it free.\n'
            '3. Paste it here. It is stored only on this phone.',
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _controller,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: 'API key',
              errorText: _error,
              errorMaxLines: 3,
              border: const OutlineInputBorder(),
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: _checking ? null : _submit,
          child: Text(_checking ? 'Checking…' : 'Save'),
        ),
      ],
    );
  }
}
