import 'dart:async';

import 'package:fluent_tts/fluent_tts.dart';
import 'package:fluent_tts/widgets.dart';
import 'package:material_ui/material_ui.dart';

void main() => runApp(
  MaterialApp(
    title: 'fluent_tts',
    theme: ThemeData(colorSchemeSeed: Colors.indigo),
    home: const LanguageTestPage(),
  ),
);

/// The three things worth testing: Croatian, Serbian in Latin script and
/// Serbian in Cyrillic. Each sample ends with the letters that only exist in
/// these languages, which is where a wrong voice gives itself away.
enum Sample {
  croatian(
    'Hrvatski',
    'hr-HR',
    'Dobar dan! Ovo je provjera hrvatskog glasa. '
        'Brzina, glasnoća i pauza trebaju raditi kako treba. '
        'Čaša, šuma, žaba, đak i ćup.',
  ),
  serbianLatin(
    'Srpski',
    'sr-RS',
    'Dobar dan! Ovo je provera srpskog glasa. '
        'Brzina, jačina zvuka i pauza treba da rade kako treba. '
        'Čaša, šuma, žaba, đak i ćup.',
  ),
  serbianCyrillic(
    'Српски',
    'sr-RS',
    'Добар дан! Ово је провера српског гласа. '
        'Брзина, јачина звука и пауза треба да раде како треба. '
        'Чаша, шума, жаба, ђак и ћуп.',
  ),
  macedonian(
    'Македонски',
    'mk-MK',
    'Добар ден! Ова е тест на македонскиот глас. '
        'Брзина, јачина и пауза треба да работат како што се очекува.',
  ),
  german(
    'Deutsch',
    'de-DE',
    'Guten Tag! Dies ist ein Test der deutschen Stimme. '
        'Geschwindigkeit, Lautstärke und Pause sollten wie erwartet funktionieren.',
  ),
  italian(
    'Italiano',
    'it-IT',
    'Buongiorno! Questo è un test della voce italiana. '
        'Velocità, volume e pausa dovrebbero funzionare come previsto.',
  );

  const Sample(this.label, this.language, this.text);

  final String label;

  /// Language tag the text is spoken in.
  final String language;
  final String text;
}

class LanguageTestPage extends StatefulWidget {
  const LanguageTestPage({super.key});

  @override
  State<LanguageTestPage> createState() => _LanguageTestPageState();
}

class _LanguageTestPageState extends State<LanguageTestPage> {
  final _tts = FluentTts();
  final _text = TextEditingController(text: Sample.croatian.text);

  Sample _sample = Sample.croatian;
  List<Voice> _allVoices = const [];
  bool _showAllVoices = false;

  /// The chosen voice, or null for "Automatic": the language is passed and
  /// the plugin finds a voice for it.
  Voice? _voice;
  double _rate = 1.0;
  double _volume = 1.0;

  bool _speaking = false;
  bool _paused = false;
  String _status = 'Loading voices…';
  String _spoken = '';
  SpeechWord? _word;
  StreamSubscription<SpeechEvent>? _events;

  /// The voices offered in the dropdown, below "Automatic".
  List<Voice> get _choices => _showAllVoices
      ? _allVoices
      : [
          for (final voice in _allVoices)
            if (voice.speaks(_sample.language.split('-').first)) voice,
        ];

  SpeechOptions get _options => SpeechOptions(
    voice: _voice,
    language: _voice == null ? _sample.language : null,
    rate: _rate,
    volume: _volume,
  );

  @override
  void initState() {
    super.initState();
    _loadVoices();
  }

  Future<void> _loadVoices({bool refresh = false}) async {
    try {
      final voices = await _tts.voices(refresh: refresh);
      if (!mounted) return;
      setState(() {
        _allVoices = voices;
        _pickVoice();
      });
    } on TtsException catch (e) {
      if (mounted) setState(() => _status = e.message);
    }
  }

  /// Keeps the selected voice if it is still offered, otherwise falls back
  /// to "Automatic". Call inside `setState`.
  void _pickVoice() {
    final choices = _choices;
    if (!choices.contains(_voice)) _voice = null;
    if (_speaking) return;
    _status = choices.isEmpty
        ? 'No ${_sample.label} voice is installed. Press Play to see what '
              '"Automatic" does about that.'
        : '${choices.length} ${_sample.label} voice(s) installed. Press Play.';
  }

  /// Shows another language's text. What is being spoken belongs to the
  /// language just left, so it is stopped.
  void _selectSample(Sample sample) {
    if (sample == _sample) return;
    if (_speaking) _stop();
    setState(() {
      _sample = sample;
      _text.text = sample.text;
      _pickVoice();
    });
  }

  /// Continues if speech is paused; otherwise starts the text from the
  /// beginning, replacing whatever is being spoken.
  Future<void> _play() async {
    if (_paused) {
      try {
        if (!await _tts.resume() && mounted) {
          setState(() => _status = 'The engine could not resume.');
        }
      } on TtsException catch (e) {
        if (mounted) setState(() => _status = e.message);
      }
      return;
    }
    final utterance = _tts.speak(_text.text, options: _options);
    _events?.cancel();
    setState(() {
      _spoken = utterance.text;
      _word = null;
      _speaking = true;
      _paused = false;
      _status = 'Starting…';
    });
    _events = utterance.events.listen((event) {
      if (!mounted) return;
      setState(() {
        switch (event) {
          case SpeechStarted():
            _status = _describe(utterance);
          case SpeechWord():
            _word = event;
          case SpeechMuted():
            _status = 'The device volume is at zero. Turn it up to hear this.';
          case SpeechPaused():
            _paused = true;
            _status = 'Paused. Play continues; Stop then Play starts over.';
          case SpeechResumed():
            _paused = false;
            _status = _describe(utterance);
          case SpeechCompleted():
            _finish('Finished');
          case SpeechCancelled():
            _finish('Stopped');
          case SpeechFailed(:final error):
            _finish('Failed: ${error.message}');
        }
      });
      if (event is SpeechFailed) {
        final error = event.error;
        if (error is VoiceUnavailableException) _onVoiceUnavailable(error);
      }
    });
  }

  /// The language has no voice: let the user choose between installing
  /// one (the dialog's button takes them to the right settings screen) and
  /// a voice of a related language.
  Future<void> _onVoiceUnavailable(VoiceUnavailableException error) async {
    // speakAgain is off because this page starts the utterance itself, to
    // keep following its events.
    final choice = await showMissingVoiceDialog(
      context,
      error,
      speakAgain: false,
    );
    if (!mounted) return;
    switch (choice) {
      case MissingVoiceChoice.useRelated:
        await _play();
      case MissingVoiceChoice.install:
        setState(() {
          _status = _tts.canOpenVoiceSettings
              ? 'Install a voice, come back, and press the reload button.'
              : 'Install a voice here: ${_tts.voiceInstallHint}';
        });
      case MissingVoiceChoice.cancel:
        break;
    }
  }

  /// Says which voice is reading [utterance], and why if it is a stand-in.
  String _describe(Utterance utterance) {
    final substitute = utterance.substituteVoice;
    if (substitute != null) {
      return 'No ${_sample.label} voice is installed, so ${substitute.name} '
          '(${substitute.locale}) is reading it'
          '${utterance.transliterated ? ', with the text converted to Latin script' : ''}.';
    }
    final voice = utterance.options.voice;
    return voice == null
        ? 'Speaking with the system\'s ${utterance.options.language} voice'
        : 'Speaking with ${voice.name} (${voice.locale})';
  }

  /// Call inside `setState`.
  void _finish(String status) {
    _speaking = false;
    _paused = false;
    _word = null;
    _status = status;
  }

  Future<void> _pause() async {
    try {
      if (!await _tts.pause() && mounted) {
        setState(() => _status = 'The engine could not pause.');
      }
    } on TtsException catch (e) {
      if (mounted) setState(() => _status = e.message);
    }
  }

  Future<void> _stop() async {
    try {
      await _tts.stop();
    } on TtsException catch (e) {
      if (mounted) setState(() => _status = e.message);
    }
  }

  /// Applies the sliders and the voice to what is being spoken, from the
  /// current word on, without starting over.
  void _applyOptions() {
    if (_speaking) _tts.changeOptions(_options);
  }

  Future<void> _openVoiceSettings() async {
    final opened = await _tts.openVoiceSettings();
    if (!mounted) return;
    setState(() {
      _status = opened
          ? 'Install a voice, come back, and press the reload button.'
          : 'Install a voice here: ${_tts.voiceInstallHint}';
    });
  }

  /// Speaks the current text at normal speed and at the slider's speed, and
  /// shows how much faster the second one really was.
  Future<void> _measureSpeed() async {
    final text = _text.text;
    final base = _options;

    Future<Duration?> time(double rate) async {
      final utterance = _tts.speak(text, options: base.copyWith(rate: rate));
      final watch = Stopwatch();
      final events = utterance.events.listen((event) {
        if (event is SpeechStarted) watch.start();
      });
      final outcome = await utterance.done;
      watch.stop();
      await events.cancel();
      final measured =
          outcome == SpeechOutcome.completed && watch.elapsedMilliseconds > 0;
      return measured ? watch.elapsed : null;
    }

    final asked = _rate;
    _events?.cancel();
    setState(() {
      _word = null;
      _spoken = text;
      _speaking = false;
      _paused = false;
      _status = 'Measuring at 1.0×…';
    });
    try {
      final normal = await time(1.0);
      if (!mounted || normal == null) return;
      setState(() => _status = 'Measuring at ${asked.toStringAsFixed(1)}×…');
      final changed = await time(asked);
      if (!mounted || changed == null) return;
      final measured = normal.inMilliseconds / changed.inMilliseconds;
      setState(() {
        _status =
            'Asked for ${asked.toStringAsFixed(1)}×, '
            'measured ${measured.toStringAsFixed(2)}×';
      });
    } on TtsException catch (e) {
      if (mounted) setState(() => _status = e.message);
    }
  }

  @override
  void dispose() {
    _events?.cancel();
    _tts.stop();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final choices = _choices;
    final word = _word;
    final reading = _speaking && !_paused;

    return Scaffold(
      appBar: AppBar(title: const Text('fluent_tts · hrvatski / srpski')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SegmentedButton<Sample>(
            segments: [
              for (final sample in Sample.values)
                ButtonSegment<Sample>(value: sample, label: Text(sample.label)),
            ],
            selected: {_sample},
            onSelectionChanged: (selection) => _selectSample(selection.first),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _text,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: 'Text',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),

          // Voice
          Row(
            children: [
              Expanded(
                child: DropdownButton<Voice?>(
                  isExpanded: true,
                  value: _voice,
                  items: [
                    DropdownMenuItem<Voice?>(
                      value: null,
                      child: Text('Automatic (${_sample.language})'),
                    ),
                    for (final voice in choices)
                      DropdownMenuItem<Voice?>(
                        value: voice,
                        child: Text(
                          voice.quality == VoiceQuality.standard
                              ? '${voice.name} · ${voice.locale}'
                              : '${voice.name} · ${voice.locale} · '
                                    '${voice.quality.name}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (voice) {
                    setState(() => _voice = voice);
                    _applyOptions();
                  },
                ),
              ),
              IconButton(
                tooltip: 'Reload the voice list',
                onPressed: () => _loadVoices(refresh: true),
                icon: const Icon(Icons.refresh),
              ),
              IconButton(
                tooltip: 'Open the system voice settings',
                onPressed: _openVoiceSettings,
                icon: const Icon(Icons.settings_voice),
              ),
            ],
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('Show voices of all languages'),
            value: _showAllVoices,
            onChanged: (value) => setState(() {
              _showAllVoices = value ?? false;
              _pickVoice();
            }),
          ),

          // Speed and volume
          _LabelledSlider(
            label: 'Speed',
            valueLabel: '${_rate.toStringAsFixed(1)}×',
            value: _rate,
            min: 0.5,
            max: 2.0,
            divisions: 15,
            onChanged: (value) => setState(() => _rate = value),
            onChangeEnd: _tts.changeRate,
          ),
          _LabelledSlider(
            label: 'Volume',
            valueLabel: '${(_volume * 100).round()}%',
            value: _volume,
            min: 0.0,
            max: 1.0,
            divisions: 10,
            onChanged: (value) => setState(() => _volume = value),
            onChangeEnd: _tts.changeVolume,
          ),
          Text(
            'Changes apply when you let go of a slider: speech continues '
            'from the current word with the new setting.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 16),

          // Controls
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
                onPressed: _play,
                icon: const Icon(Icons.play_arrow),
                label: const Text('Play'),
              ),
              OutlinedButton.icon(
                onPressed: reading ? _pause : null,
                icon: const Icon(Icons.pause),
                label: const Text('Pause'),
              ),
              OutlinedButton.icon(
                onPressed: _speaking ? _stop : null,
                icon: const Icon(Icons.stop),
                label: const Text('Stop'),
              ),
              IconButton.outlined(
                tooltip: 'Previous sentence',
                onPressed: _speaking ? _tts.previousSentence : null,
                icon: const Icon(Icons.skip_previous),
              ),
              IconButton.outlined(
                tooltip: 'Next sentence',
                onPressed: _speaking ? _tts.nextSentence : null,
                icon: const Icon(Icons.skip_next),
              ),
              TextButton(
                onPressed: _measureSpeed,
                child: const Text('Measure speed'),
              ),
            ],
          ),
          const SizedBox(height: 20),

          // Status and the text being spoken, with the current word marked
          Text(_status, style: theme.textTheme.labelLarge),
          const SizedBox(height: 8),
          if (word == null)
            Text(_spoken, style: theme.textTheme.titleMedium)
          else
            Text.rich(
              TextSpan(
                style: theme.textTheme.titleMedium,
                children: [
                  TextSpan(text: _spoken.substring(0, word.start)),
                  TextSpan(
                    text: word.word,
                    style: TextStyle(
                      backgroundColor: theme.colorScheme.primaryContainer,
                    ),
                  ),
                  TextSpan(text: _spoken.substring(word.end)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _LabelledSlider extends StatelessWidget {
  const _LabelledSlider({
    required this.label,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final String label;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(width: 64, child: Text(label)),
        Expanded(
          child: Slider(
            value: value,
            min: min,
            max: max,
            divisions: divisions,
            label: valueLabel,
            onChanged: onChanged,
            onChangeEnd: onChangeEnd,
          ),
        ),
        SizedBox(width: 48, child: Text(valueLabel, textAlign: TextAlign.end)),
      ],
    );
  }
}
