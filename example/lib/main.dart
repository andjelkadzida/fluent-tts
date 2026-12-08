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

/// The texts to test with. Croatian, Serbian in Latin script and Serbian in
/// Cyrillic come first: each of them ends with the letters that only exist
/// in these languages, which is where a wrong voice gives itself away.
enum Sample {
  croatian(
    'Hrvatski',
    'hr-HR',
    'Dobar dan! Ovo je provjera hrvatskog glasa. '
        'Brzina, glasnoća i pauza trebaju raditi kako treba. '
        'Jutros smo krenuli u šetnju uz rijeku, dok se grad polako budio. '
        'Na tržnici smo kupili svježe voće, kruh i cvijeće za stol. '
        'Poslije ručka posjetit ćemo knjižnicu i odabrati novu knjigu. '
        'Ovaj duži tekst daje dovoljno vremena za promjenu brzine čitanja, '
        'zaustavljanje govora i nastavak od iste riječi. '
        'Poslušajte kako glas izgovara pitanja: kamo idemo sutra? '
        'Ako bude sunčano, ponijet ćemo vodu i provesti dan u prirodi. '
        'Na kraju pažljivo poslušajte ove riječi: '
        'Čaša, šuma, žaba, đak i ćup.',
  ),
  serbianLatin(
    'Srpski',
    'sr-RS',
    'Dobar dan! Ovo je provera srpskog glasa. '
        'Brzina, jačina zvuka i pauza treba da rade kako treba. '
        'Jutros smo krenuli u šetnju pored reke, dok se grad polako budio. '
        'Na pijaci smo kupili sveže voće, hleb i cveće za sto. '
        'Posle ručka posetićemo biblioteku i izabrati novu knjigu. '
        'Ovaj duži tekst daje dovoljno vremena za promenu brzine čitanja, '
        'zaustavljanje govora i nastavak od iste reči. '
        'Poslušajte kako glas izgovara pitanja: kuda idemo sutra? '
        'Ako bude sunčano, ponećemo vodu i provesti dan u prirodi. '
        'Na kraju pažljivo poslušajte ove reči: '
        'Čaša, šuma, žaba, đak i ćup.',
  ),
  serbianCyrillic(
    'Српски',
    'sr-RS',
    'Добар дан! Ово је провера српског гласа. '
        'Брзина, јачина звука и пауза треба да раде како треба. '
        'Јутрос смо кренули у шетњу поред реке, док се град полако будио. '
        'На пијаци смо купили свеже воће, хлеб и цвеће за сто. '
        'После ручка посетићемо библиотеку и изабрати нову књигу. '
        'Овај дужи текст даје довољно времена за промену брзине читања, '
        'заустављање говора и наставак од исте речи. '
        'Послушајте како глас изговара питања: куда идемо сутра? '
        'Ако буде сунчано, понећемо воду и провести дан у природи. '
        'На крају пажљиво послушајте ове речи: '
        'Чаша, шума, жаба, ђак и ћуп.',
  ),
  macedonian(
    'Македонски',
    'mk-MK',
    'Добар ден! Ова е тест на македонскиот глас. '
        'Брзина, јачина и пауза треба да работат како што се очекува. '
        'Утрово тргнавме на прошетка покрај реката, додека градот се будеше. '
        'На пазарот купивме свежо овошје, леб и цвеќе за масата. '
        'По ручекот ќе ја посетиме библиотеката и ќе избереме нова книга. '
        'Овој подолг текст остава доволно време за промена на брзината, '
        'запирање на говорот и продолжување од истиот збор. '
        'Слушнете како гласот поставува прашање: каде ќе одиме утре? '
        'Ако биде сончево, ќе земеме вода и ќе го поминеме денот во природа. '
        'На крајот споредете го изговорот на кратките и долгите реченици.',
  ),
  english(
    'English',
    'en-US',
    'Good afternoon! This is a test of the English voice. '
        'Speed, volume, pause and stop should work as expected. '
        'This morning we walked beside the river while the town slowly woke up. '
        'At the market we bought fresh fruit, bread and flowers for the table. '
        'After lunch we will visit the library and choose a new book. '
        'This longer passage leaves enough time to change the reading speed, '
        'stop the speech and continue from the same word. '
        'Listen to how the voice asks a question: where shall we go tomorrow? '
        'If it is sunny, we will bring water and spend the day outdoors. '
        'Finally, compare the rhythm of the short and long sentences.',
  ),
  german(
    'Deutsch',
    'de-DE',
    'Guten Tag! Dies ist ein Test der deutschen Stimme. '
        'Geschwindigkeit, Lautstärke und Pause sollten wie erwartet funktionieren. '
        'Heute Morgen gingen wir am Fluss spazieren, während die Stadt erwachte. '
        'Auf dem Markt kauften wir frisches Obst, Brot und Blumen für den Tisch. '
        'Nach dem Mittagessen besuchen wir die Bibliothek und wählen ein Buch aus. '
        'Dieser längere Text lässt genug Zeit, die Lesegeschwindigkeit zu ändern, '
        'die Sprache anzuhalten und beim gleichen Wort fortzufahren. '
        'Hören Sie, wie die Stimme eine Frage stellt: Wohin gehen wir morgen? '
        'Wenn die Sonne scheint, nehmen wir Wasser mit und bleiben im Freien. '
        'Vergleichen Sie zum Schluss den Rhythmus der kurzen und langen Sätze.',
  ),
  italian(
    'Italiano',
    'it-IT',
    'Buongiorno! Questo è un test della voce italiana. '
        'Velocità, volume e pausa dovrebbero funzionare come previsto. '
        'Questa mattina abbiamo passeggiato lungo il fiume mentre la città si svegliava. '
        'Al mercato abbiamo comprato frutta fresca, pane e fiori per la tavola. '
        'Dopo pranzo visiteremo la biblioteca e sceglieremo un nuovo libro. '
        'Questo testo più lungo lascia il tempo di cambiare la velocità di lettura, '
        'interrompere la voce e riprendere dalla stessa parola. '
        'Ascoltate come la voce pone una domanda: dove andremo domani? '
        'Se ci sarà il sole, porteremo acqua e passeremo la giornata fuori. '
        'Infine, confrontate il ritmo delle frasi brevi e di quelle lunghe.',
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

  /// True while "Measure speed" is running.
  bool _measuring = false;

  /// The speed of the measured run in progress.
  double? _measuredRate;

  /// The user ended the measurement: Stop, or another language. Kept apart
  /// from [_measureAgain] so that ending it can never start another run.
  bool _measureCancelled = false;

  /// The speed bar was let go at another speed during the measured run,
  /// which therefore starts over at the new speed.
  bool _measureAgain = false;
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
    if (_speaking || _measuring) _stop();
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
    // Set before anything is awaited: this ends a measurement for good.
    if (_measuring) _measureCancelled = true;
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

  /// The speed bar was let go at [rate].
  void _onRateChosen(double rate) {
    if (!_measuring) {
      // Speech continues from the current word at the new speed.
      _tts.changeRate(rate);
      return;
    }
    // A measurement starts over at the new speed to time the whole text.
    final measured = _measuredRate;
    if (measured != null && measured != rate) _restartMeasuredRun();
  }

  /// Cuts the measured run short so that [_measureSpeed] starts it over at
  /// the speed the bar shows now. Unlike [_stop], this does not end the
  /// measurement.
  Future<void> _restartMeasuredRun() async {
    _measureAgain = true;
    try {
      await _tts.stop();
    } on TtsException catch (e) {
      // The run could not be cut short. It is still measured again once it
      // has finished, because [_measureAgain] stays set.
      if (mounted) setState(() => _status = e.message);
    }
  }

  /// Reads the text only at the speed bar's speed and shows how long it took.
  ///
  /// The measurement stays in step with the speed bar: the speed is taken
  /// from the bar at the moment its run starts, and letting the bar go at
  /// another speed during that run starts the run over at the new speed.
  ///
  /// Stop and a change of language end it. Nothing but the speed bar being
  /// let go ever starts another run.
  Future<void> _measureSpeed() async {
    if (_measuring) return;
    final text = _text.text;
    final base = _options;

    // How long the text takes at [rate], or null if it was stopped.
    Future<Duration?> time(double rate) async {
      final utterance = _tts.speak(text, options: base.copyWith(rate: rate));
      final watch = Stopwatch();
      final events = utterance.events.listen((event) {
        if (event is SpeechStarted) watch.start();
      });
      try {
        final outcome = await utterance.done;
        watch.stop();
        final measured =
            outcome == SpeechOutcome.completed && watch.elapsedMilliseconds > 0;
        return measured ? watch.elapsed : null;
      } finally {
        watch.stop();
        await events.cancel();
      }
    }

    String times(double rate) => '${rate.toStringAsFixed(1)}×';
    String seconds(Duration time) =>
        '${(time.inMilliseconds / 1000).toStringAsFixed(1)} s';

    _events?.cancel();
    setState(() {
      _measuring = true;
      _measuredRate = null;
      _measureCancelled = false;
      _measureAgain = false;
      _word = null;
      _spoken = text;
      _speaking = false;
      _paused = false;
      _status = 'Starting measurement…';
    });

    var status = 'Measurement stopped.';
    try {
      while (true) {
        if (_measureCancelled) return;
        _measureAgain = false;
        // Read the bar now, not when the button was pressed.
        final rate = _rate;
        setState(() {
          _measuredRate = rate;
          _status = 'Measuring at ${times(rate)}, the speed on the bar…';
        });
        final elapsed = await time(rate);
        if (!mounted || _measureCancelled) return;
        // Only the bar being let go at another speed starts the run over.
        // A drag that is still in progress does not, and neither does a
        // run that ended for any other reason.
        if (_measureAgain) continue;
        if (elapsed != null) {
          status =
              'Speed bar at ${times(rate)}: text took ${seconds(elapsed)}.';
        }
        break;
      }
    } on TtsException catch (e) {
      status = e.message;
    } finally {
      if (mounted) {
        setState(() {
          _measuring = false;
          _measuredRate = null;
          _measureCancelled = false;
          _measureAgain = false;
          _status = status;
        });
      }
    }
  }

  @override
  void dispose() {
    _events?.cancel();
    _tts.stop();
    _text.dispose();
    super.dispose();
  }

  // Sizes at which the layout changes.
  static const double _wideFrom = 840; // tablets in landscape, desktops
  static const double _landscapeFrom = 560; // a phone turned on its side
  static const double _pinReadoutFrom = 420; // height needed to pin the text
  static const double _columnWidth = 640; // comfortable width of one column

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('fluent_tts · hrvatski / srpski')),
      // SafeArea keeps everything clear of notches and system bars, which
      // sit on the sides in landscape and at the top and bottom in portrait.
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final height = constraints.maxHeight;
            final padding = EdgeInsets.all(
              width < 600 || height < 600 ? 16 : 24,
            );

            // The space decides, not the device: a desktop window, a tablet
            // in split screen and a rotated phone are all handled alike.
            final landscape = width > height;
            if (width >= _wideFrom || (landscape && width >= _landscapeFrom)) {
              return _buildSideBySide(
                context,
                padding,
                large: width >= _wideFrom,
              );
            }
            if (height >= _pinReadoutFrom) {
              return _buildStacked(context, padding, height);
            }
            return _buildSingleScroll(context, padding);
          },
        ),
      ),
    );
  }

  /// Landscape and wide windows: the controls on the left and what is being
  /// read on the right. Each side scrolls on its own, so the text stays in
  /// view while the controls are used, however little height there is.
  Widget _buildSideBySide(
    BuildContext context,
    EdgeInsets padding, {
    required bool large,
  }) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1200),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 5,
              child: ListView(
                padding: padding,
                children: _buildControls(context),
              ),
            ),
            const VerticalDivider(width: 1),
            Expanded(
              flex: 4,
              child: ListView(
                padding: padding,
                children: _buildReadout(context, large: large),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Portrait: the controls scroll in the upper part, and what is being read
  /// is pinned below them, so the marked word is visible without scrolling.
  /// The pinned part takes what its text needs, up to a third of the height.
  Widget _buildStacked(
    BuildContext context,
    EdgeInsets padding,
    double height,
  ) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _columnWidth),
              child: ListView(
                padding: padding,
                children: _buildControls(context),
              ),
            ),
          ),
        ),
        const Divider(height: 1),
        Material(
          color: theme.colorScheme.surfaceContainerLow,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: height / 3),
            child: SingleChildScrollView(
              padding: padding,
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: _columnWidth),
                  child: SizedBox(
                    width: double.infinity,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: _buildReadout(context, large: false),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// Too little room for two parts, for example a small phone with the
  /// keyboard open: everything in one scrolling column.
  Widget _buildSingleScroll(BuildContext context, EdgeInsets padding) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _columnWidth),
        child: ListView(
          padding: padding,
          children: [
            ..._buildControls(context),
            const SizedBox(height: 20),
            ..._buildReadout(context, large: false),
          ],
        ),
      ),
    );
  }

  /// Everything the user sets and presses: language, text, voice, speed,
  /// volume and the transport buttons.
  List<Widget> _buildControls(BuildContext context) {
    final theme = Theme.of(context);
    final choices = _choices;
    final reading = _speaking && !_paused;

    return [
      // Language. Chips wrap onto as many lines as the width needs, which a
      // segmented button cannot do.
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final sample in Sample.values)
            ChoiceChip(
              label: Text(sample.label),
              selected: sample == _sample,
              onSelected: (_) => _selectSample(sample),
            ),
        ],
      ),
      const SizedBox(height: 16),
      TextField(
        key: GlobalObjectKey(_text),
        controller: _text,
        minLines: 3,
        maxLines: 6,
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
                  child: Text(
                    'Automatic (${_sample.language})',
                    overflow: TextOverflow.ellipsis,
                  ),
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
        onChangeEnd: _onRateChosen,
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

      // Transport. The buttons wrap when they do not fit on one line.
      Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          FilledButton.icon(
            onPressed: _measuring ? null : _play,
            icon: const Icon(Icons.play_arrow),
            label: const Text('Play'),
          ),
          OutlinedButton.icon(
            onPressed: reading ? _pause : null,
            icon: const Icon(Icons.pause),
            label: const Text('Pause'),
          ),
          OutlinedButton.icon(
            onPressed: _speaking || _measuring ? _stop : null,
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
            onPressed: _measuring ? null : _measureSpeed,
            child: Text(
              _measuring
                  ? 'Measuring…'
                  : 'Measure speed at ${_rate.toStringAsFixed(1)}×',
            ),
          ),
        ],
      ),
    ];
  }

  /// The status line and the text being spoken, with the current word
  /// marked. [large] is for wide windows, where it has a roomy pane to itself.
  List<Widget> _buildReadout(BuildContext context, {required bool large}) {
    final theme = Theme.of(context);
    final word = _word;
    final textStyle = large
        ? theme.textTheme.headlineSmall
        : theme.textTheme.titleMedium;

    return [
      Text(_status, style: theme.textTheme.labelLarge),
      const SizedBox(height: 8),
      if (word == null)
        Text(_spoken, style: textStyle)
      else
        Text.rich(
          TextSpan(
            style: textStyle,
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
    ];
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
    final slider = Slider(
      value: value,
      min: min,
      max: max,
      divisions: divisions,
      label: valueLabel,
      onChanged: onChanged,
      onChangeEnd: onChangeEnd,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        // Very narrow, or with large text: the label and value go above the
        // slider, so the slider keeps the full width.
        if (constraints.maxWidth < 320) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [Text(label), Text(valueLabel)],
              ),
              slider,
            ],
          );
        }
        return Row(
          children: [
            SizedBox(width: 64, child: Text(label)),
            Expanded(child: slider),
            SizedBox(
              width: 48,
              child: Text(valueLabel, textAlign: TextAlign.end),
            ),
          ],
        );
      },
    );
  }
}
