import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'models.dart';
import 'platform.dart';
import 'text_chunks.dart';
import 'transliteration.dart';

/// A piece of text that was handed to [FluentTts].
///
/// Returned synchronously by [FluentTts.speak], so listeners can be attached
/// before the first event arrives.
class Utterance {
  Utterance._(this.id, this.text, this._options, this._filePath, this.silence) {
    // A failure nobody awaits must not become an unhandled async error.
    // Anyone who does await [done] still receives it.
    _completer.future.ignore();
  }

  /// Unique id, also carried by every [SpeechEvent] of this utterance.
  final String id;

  /// The text being spoken. Empty for a [silence].
  final String text;

  /// Destination file for [FluentTts.synthesizeToFile], otherwise null.
  ///
  /// If only a file name was given, this becomes the full path once the
  /// render starts, and is the full path when [done] completes.
  String? get filePath => _filePath;
  String? _filePath;

  /// Length of the pause, for utterances made by [FluentTts.silence];
  /// otherwise null.
  final Duration? silence;

  SpeechOptions _options;

  /// The options it is spoken with. [FluentTts.changeOptions] replaces them.
  SpeechOptions get options => _options;

  /// The voice of a related language that is speaking this utterance because
  /// no voice for the requested language is installed; otherwise null. Known
  /// once the utterance has started.
  Voice? get substituteVoice => _substituteVoice;
  Voice? _substituteVoice;

  /// Whether the text is being converted to another script for
  /// [substituteVoice] (Serbian Cyrillic read by a Croatian voice). Word
  /// offsets still refer to the original [text].
  bool get transliterated => _transliterated;
  bool _transliterated = false;

  /// Offset in [text] of the word being spoken. On platforms that do not
  /// report words, the offset speech last started from.
  int get position => _position;
  int _position = 0;

  // The platform is given the text from [_offset] on, as one "segment".
  // Seeking or changing options starts a new segment; the segment number is
  // part of the id the platform sees, so its reports about an earlier
  // segment can be told apart and dropped.
  int _offset = 0;
  int _segment = 0;
  bool _started = false;

  /// Its options were changed while it was paused: resuming has to send it
  /// again, because the platform still holds it with the old ones.
  bool _resendOnResume = false;

  /// Paused before the platform began to speak it: nothing is with the
  /// platform, and resuming sends it.
  bool _held = false;

  /// Whether the voice for [SpeechOptions.language] has been looked up.
  bool _voiceResolved = false;

  /// Set when the current segment was converted before being sent.
  Transliteration? _spokenAs;

  String get _platformId => '$id#$_segment';

  bool get _isSpeech => _filePath == null && silence == null;

  final StreamController<SpeechEvent> _controller =
      StreamController<SpeechEvent>.broadcast();
  final Completer<SpeechOutcome> _completer = Completer<SpeechOutcome>();

  /// Events of this utterance only. Closes when the utterance ends.
  Stream<SpeechEvent> get events => _controller.stream;

  /// Word boundaries as they are spoken, handy for highlighting text.
  Stream<SpeechWord> get words =>
      events.where((e) => e is SpeechWord).cast<SpeechWord>();

  /// Completes when the utterance ends. Throws [TtsException] if it failed.
  Future<SpeechOutcome> get done => _completer.future;

  /// Whether the utterance has ended, for any reason.
  bool get isFinished => _completer.isCompleted;

  void _end(SpeechEvent last, {SpeechOutcome? outcome, TtsException? error}) {
    if (_completer.isCompleted) return;
    _controller.add(last);
    if (error != null) {
      _completer.completeError(error);
    } else {
      _completer.complete(outcome);
    }
    _controller.close();
  }

  @override
  String toString() => 'Utterance($id)';
}

/// Entry point of the plugin, and a singleton.
///
/// A device has one speech engine, so the app has one [FluentTts]. Both
/// `FluentTts()` and [FluentTts.instance] return that same object, created
/// on first use; there is no way to construct a second one.
///
/// This class owns the queue. The platform underneath ([TtsPlatform]) only
/// ever handles one utterance at a time, which is why queueing, flushing,
/// seeking and per-utterance options behave identically on every platform.
///
/// ```dart
/// final tts = FluentTts();
///
/// // Speak and wait until it has been said.
/// await tts.speak('Hello').done;
///
/// // Highlight words as they are spoken.
/// final utterance = tts.speak(article);
/// utterance.words.listen((w) => highlight(w.start, w.end));
/// ```
class FluentTts {
  /// Returns the shared instance, creating it on first use.
  factory FluentTts() => _instance ??= FluentTts._();

  FluentTts._();

  static FluentTts? _instance;

  /// The shared instance; the same object `FluentTts()` returns.
  static FluentTts get instance => FluentTts();

  /// Discards the shared instance so the next test starts from a clean one,
  /// bound to whatever [TtsPlatform.instance] is at that point.
  ///
  /// Everything still pending ends as cancelled.
  @visibleForTesting
  static void resetForTesting() {
    final old = _instance;
    _instance = null;
    if (old == null) return;
    old._drop();
    old._platformEvents?.cancel();
    old._events.close();
  }

  /// Languages close enough that a voice of one can read the others when
  /// the right voice is not installed: Serbian (`sr`), Montenegrin (`cnr`),
  /// Bosnian (`bs`) and Croatian (`hr`). For each language, the others in
  /// the order they are tried.
  static const Map<String, List<String>> defaultRelatedLanguages = {
    'sr': ['cnr', 'bs', 'hr'],
    'cnr': ['sr', 'bs', 'hr'],
    'bs': ['hr', 'cnr', 'sr'],
    'hr': ['bs', 'cnr', 'sr'],
  };

  /// For each language code, the languages whose voices may stand in for it,
  /// in the order they are tried. See [VoiceFallback].
  Map<String, List<String>> relatedLanguages = defaultRelatedLanguages;

  /// The language the app speaks, as a tag such as `sr` or `sr-Latn-RS`.
  ///
  /// Every utterance that names neither a voice nor a language is spoken in
  /// it, which is what lets `tts.speak(text)` pick the right voice, use a
  /// related one when needed, and tell the user when a voice is missing.
  ///
  /// `FluentTtsScope` from `package:fluent_tts/widgets.dart` keeps it in
  /// step with the app's own language. Set it yourself if you do not use
  /// that widget. While it is null, such utterances are left to the
  /// platform's default voice.
  ///
  /// Changing it to another language cancels the speech that is in the old
  /// one, whether it is being spoken or waiting: that text belongs to the
  /// language the app has just left. Everything else carries on: speech that
  /// named a voice or another language of its own, silences, and files being
  /// rendered. A change of region or script only (`sr-Latn-RS` to
  /// `sr-Cyrl-RS`) cancels nothing.
  String? get language => _language;
  String? _language;

  set language(String? value) {
    final old = _language;
    _language = value;
    if (old == null || value == null) return;
    final left = _baseLanguage(old);
    if (left == _baseLanguage(value)) return;

    bool inOldLanguage(Utterance utterance) {
      final options = utterance._options;
      final spoken = options.language;
      return utterance._isSpeech &&
          options.voice == null &&
          spoken != null &&
          _baseLanguage(spoken) == left;
    }

    // Only what is in the old language goes; the rest keeps its place.
    final cancelled = <Utterance>[];
    final active = _active;
    var stopActive = false;
    if (active != null && inOldLanguage(active)) {
      stopActive = true;
      _release();
      cancelled.add(active);
    }
    _waiting.removeWhere((utterance) {
      if (!inOldLanguage(utterance)) return false;
      cancelled.add(utterance);
      return true;
    });
    for (final utterance in cancelled) {
      _close(utterance, SpeechOutcome.cancelled);
    }
    if (stopActive) {
      // The platform is only told to stop when it is speaking one of them;
      // whatever is next in the queue then takes its turn.
      _ignore(_platform.stop());
      _pump();
    }
  }

  /// The options of every utterance that is given none: a plain
  /// `speak(text)` uses them. They start out as normal speed (`1.0`), normal
  /// pitch and full volume, in the app's [language].
  ///
  /// Set them once, for example from the app's settings, and no call has to
  /// pass options again:
  ///
  /// ```dart
  /// tts.defaults = const SpeechOptions(rate: 1.2);
  /// ```
  ///
  /// [changeRate], [changeVolume] and [changePitch] keep them up to date, so
  /// an app whose speed slider calls `changeRate` has nothing to store.
  SpeechOptions defaults = const SpeechOptions();

  /// Whether to open the system's voice settings by itself, without asking,
  /// when an utterance needs a voice that is not installed and there is no
  /// related voice to offer. Off by default: the user should get a button to
  /// press (see `showMissingVoiceDialog` and `MissingVoicePrompt` in
  /// `package:fluent_tts/widgets.dart`), which then calls
  /// [openVoiceSettings].
  ///
  /// When on, the settings are opened at most once per language until the
  /// voice list is refreshed, and only on platforms where an app can open
  /// them (see [canOpenVoiceSettings]).
  bool openSettingsWhenVoiceMissing = false;

  /// Languages for which the user has agreed to a related voice (see
  /// [allowRelatedVoice]).
  final Set<String> _relatedAllowed = <String>{};

  /// Records that the user is happy for a related voice to read [language]
  /// (Croatian for Serbian, say). Only matters for
  /// [VoiceFallback.askFirst], which uses a related voice from then on;
  /// [VoiceFallback.automatic] never asks.
  ///
  /// Not remembered between app launches; store the choice and call this at
  /// startup if it should be.
  void allowRelatedVoice(String language) =>
      _relatedAllowed.add(_baseLanguage(language));

  /// Whether [openVoiceSettings] can take the user to the system's voice
  /// settings on this platform. Where it cannot (iOS, web, Linux), show
  /// [voiceInstallHint] instead.
  bool get canOpenVoiceSettings =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.windows);

  /// Where the user installs voices on this platform, in words, in English.
  String get voiceInstallHint {
    if (kIsWeb) {
      return 'Voices come from the browser and the operating system. '
          'Install the language in the system\'s speech settings, then '
          'restart the browser.';
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.iOS:
        return 'Settings → Accessibility → Read & Speak (Spoken Content on '
            'older versions) → Voices';
      case TargetPlatform.macOS:
        return 'System Settings → Accessibility → Read & Speak (Spoken '
            'Content on older versions) → System voice → Manage Voices';
      case TargetPlatform.android:
        return 'Settings → System → Languages → Text-to-speech output → '
            'settings of the preferred engine → Install voice data';
      case TargetPlatform.windows:
        return 'Settings → Time & language → Speech → Manage voices → '
            'Add voices';
      case TargetPlatform.linux:
        return 'Install a Speech Dispatcher voice for the language, for '
            'example the espeak-ng package.';
      case TargetPlatform.fuchsia:
        return 'Install a voice for the language in the system settings.';
    }
  }

  /// Languages the settings have already been opened for.
  final Set<String> _settingsOpenedFor = <String>{};

  // Ids must stay unique across hot restarts: the native engine outlives the
  // Dart isolate and may still report on utterances of the previous run.
  static final String _session = DateTime.now().microsecondsSinceEpoch
      .toRadixString(36);

  // "Previous sentence" pressed this far into a sentence goes back to its
  // start; pressed earlier, it goes to the sentence before.
  static const int _restartSentenceAfter = 15;

  final TtsPlatform _platform = TtsPlatform.instance;

  /// The utterance the platform is handling right now.
  Utterance? _active;

  /// Utterances waiting for their turn, oldest first.
  final Queue<Utterance> _waiting = ListQueue<Utterance>();

  final StreamController<SpeechEvent> _events =
      StreamController<SpeechEvent>.broadcast();
  StreamSubscription<PlatformEvent>? _platformEvents;
  Future<List<Voice>>? _voices;
  AudioConfig _audio = const AudioConfig();
  bool _audioSent = false;
  bool _paused = false;
  int _nextId = 0;

  // The pause of a [silence] utterance, timed here: no platform involved.
  Timer? _silenceTimer;
  final Stopwatch _silenceWatch = Stopwatch();
  Duration _silenceLeft = Duration.zero;

  /// Events of every utterance, in order.
  Stream<SpeechEvent> get events => _events.stream;

  /// Whether anything is speaking, paused or waiting in the queue.
  bool get isBusy => _active != null || _waiting.isNotEmpty;

  /// Whether speech is currently paused.
  bool get isPaused => _paused;

  /// How many utterances have not ended yet, including the current one.
  int get pendingCount => _waiting.length + (_active == null ? 0 : 1);

  /// The utterance being spoken, rendered or paused right now, if any.
  Utterance? get current => _active;

  /// The audio behaviour in effect. Change it with [configureAudio].
  AudioConfig get audioConfig => _audio;

  /// Speaks [text] and returns a handle to follow it.
  ///
  /// With [QueueMode.flush] (the default) anything already speaking or
  /// waiting is cancelled first. With [QueueMode.add] the text waits its
  /// turn.
  ///
  /// Without [options] it is spoken with the [defaults], in the app's
  /// [language].
  ///
  /// [startAt] skips the beginning: speech starts at that offset in [text],
  /// and word offsets still refer to the whole text.
  ///
  /// If [SpeechOptions.language] is set and no voice for it is installed,
  /// [SpeechOptions.voiceFallback] decides what happens. By default a voice
  /// of a related language (Montenegrin, Bosnian or Croatian for Serbian,
  /// and so on within that family) reads it if one is installed. Otherwise the
  /// utterance fails with a [VoiceUnavailableException] instead of being
  /// read in the wrong language, so the app can offer the user a button to
  /// the voice settings (see `showMissingVoiceDialog` and
  /// `MissingVoicePrompt` in `package:fluent_tts/widgets.dart`).
  ///
  /// Long texts are fine: on Android they are split at word boundaries to
  /// fit the engine's input limit, and word offsets still refer to [text].
  Utterance speak(
    String text, {
    SpeechOptions? options,
    QueueMode mode = QueueMode.flush,
    int startAt = 0,
  }) {
    final utterance = _create(
      text,
      _inAppLanguage(options ?? defaults),
      null,
      null,
    );
    utterance._offset = min(max(startAt, 0), text.length);
    utterance._position = utterance._offset;
    return _submit(utterance, mode);
  }

  /// Renders [text] into an audio file at [path] instead of playing it.
  ///
  /// Available on iOS, macOS, Android and Windows. On web and Linux the
  /// returned utterance fails with a [TtsException] whose code is
  /// `unsupported`.
  ///
  /// [path] is either a full path, or just a file name such as `clip.wav`.
  /// A bare file name is saved in the app's own files folder (the documents
  /// folder on Apple platforms, the app's external files folder on
  /// Android); [Utterance.filePath] then tells you where it went. Windows
  /// has no such folder and needs the full path.
  ///
  /// Use a `.wav` name: Android and Windows always write WAV, and Apple
  /// platforms pick the container from the extension (`.wav` or `.caf`).
  /// The file is ready when [Utterance.done] completes. Rendering takes its
  /// turn in the same queue as speech, so it never cuts an utterance off.
  Utterance synthesizeToFile(
    String text,
    String path, {
    SpeechOptions? options,
  }) {
    return _submit(
      _create(text, _inAppLanguage(options ?? defaults), path, null),
      QueueMode.add,
    );
  }

  /// Queues a pause of [duration], for a breath between two utterances.
  ///
  /// It behaves like any other utterance: it waits its turn, reports
  /// started and completed, and can be paused, resumed and cancelled.
  Utterance silence(Duration duration, {QueueMode mode = QueueMode.add}) {
    return _submit(_create('', const SpeechOptions(), null, duration), mode);
  }

  /// Stops speaking and empties the queue.
  ///
  /// Every pending utterance ends with [SpeechOutcome.cancelled].
  Future<void> stop() {
    _drop();
    return _platform.stop();
  }

  /// Pauses the current utterance. Returns false if nothing could be paused.
  ///
  /// An utterance that has not begun to sound yet (its voice is still being
  /// looked up, or the engine is still starting) is held back instead, and
  /// [resume] speaks it from its beginning. It reports [SpeechPaused] and
  /// [SpeechResumed] like any other pause, and [SpeechStarted] only once it
  /// really starts.
  ///
  /// On Android, which has no native pause, speech resumes from the last
  /// word boundary the engine reported, or from an estimate for engines that
  /// report none. On Linux speech resumes from the start of the sentence it
  /// stopped in, and in some browsers, where the engine decides, it may too.
  Future<bool> pause() async {
    final utterance = _active;
    if (utterance == null || _paused) return false;
    if (utterance.silence != null) {
      _silenceTimer?.cancel();
      _silenceWatch.stop();
      final left = _silenceLeft - _silenceWatch.elapsed;
      _silenceLeft = left.isNegative ? Duration.zero : left;
      _paused = true;
      _emit(utterance, SpeechPaused(utterance.id));
      return true;
    }
    if (utterance._isSpeech && !utterance._started) {
      // The engine has nothing to pause yet, and some refuse and then start
      // speaking anyway. Take the utterance back; resume() sends it again.
      utterance._held = true;
      utterance._segment++; // what was already sent no longer counts
      _paused = true;
      _emit(utterance, SpeechPaused(utterance.id));
      _ignore(_platform.stop());
      return true;
    }
    return _platform.pause();
  }

  /// Continues after [pause]. Returns false if speech was not paused.
  Future<bool> resume() async {
    final utterance = _active;
    if (utterance == null) return false;
    if (utterance.silence != null) {
      if (!_paused) return false;
      _paused = false;
      _emit(utterance, SpeechResumed(utterance.id));
      _runSilence(utterance);
      return true;
    }
    if (utterance._held) {
      utterance._held = false;
      utterance._resendOnResume = false; // it is sent now, as it is
      _paused = false;
      _emit(utterance, SpeechResumed(utterance.id));
      _dispatch(utterance);
      return true;
    }
    if (_paused && utterance._resendOnResume) {
      _restart(utterance, utterance._position);
      return true;
    }
    return _platform.resume();
  }

  // ------------------------------------------------------------- reading

  /// Offset in the current utterance's text of the word being spoken, or
  /// null when nothing is being spoken. See [Utterance.position].
  int? get position {
    final utterance = _active;
    return utterance != null && utterance._isSpeech
        ? utterance._position
        : null;
  }

  /// Jumps to [offset] in the text of the utterance being spoken and
  /// continues from there. Also continues a paused utterance.
  ///
  /// Returns false if nothing is being spoken.
  bool seek(int offset) {
    final utterance = _speaking;
    if (utterance == null) return false;
    _restart(utterance, offset);
    return true;
  }

  /// Jumps to the start of the next sentence. Returns false if nothing is
  /// being spoken or the last sentence is already being read.
  bool nextSentence() {
    final utterance = _speaking;
    if (utterance == null) return false;
    for (final start in sentenceStarts(utterance.text)) {
      if (start > utterance._position) {
        _restart(utterance, start);
        return true;
      }
    }
    return false;
  }

  /// Jumps back to the start of the current sentence, or, when that sentence
  /// has only just begun, to the start of the one before it.
  ///
  /// Returns false if nothing is being spoken.
  bool previousSentence() {
    final utterance = _speaking;
    if (utterance == null) return false;
    var currentStart = 0;
    var previousStart = 0;
    for (final start in sentenceStarts(utterance.text)) {
      if (start > utterance._position) break;
      previousStart = currentStart;
      currentStart = start;
    }
    final intoSentence = utterance._position - currentStart;
    _restart(
      utterance,
      intoSentence > _restartSentenceAfter ? currentStart : previousStart,
    );
    return true;
  }

  /// Applies [options] to the utterance being spoken without starting it
  /// over: speech continues from the current word with the new speed, voice,
  /// pitch or volume. While paused, they take effect when speech resumes.
  ///
  /// [options] replace all of the utterance's options. To change only the
  /// speed, volume or pitch, use [changeRate], [changeVolume] or
  /// [changePitch].
  ///
  /// On platforms that do not report words (see [Utterance.position]) it
  /// continues from where speech last started instead.
  ///
  /// Returns false if nothing is being spoken.
  bool changeOptions(SpeechOptions options) {
    final utterance = _speaking;
    if (utterance == null) return false;
    utterance._options = _inAppLanguage(options);
    utterance._voiceResolved = false;
    utterance._substituteVoice = null;
    utterance._transliterated = false;
    _reapply(utterance);
    return true;
  }

  /// Changes the speed of speech from now on: the utterance being spoken
  /// continues from the current word at [rate] (`1.0` is normal speed), and
  /// utterances waiting in the queue are spoken at it too. Everything else
  /// about them, such as the voice, stays as it is.
  ///
  /// This is what a speed slider calls. While paused, the new speed takes
  /// effect when speech resumes. It also becomes the speed of the
  /// [defaults], so a later `speak(text)` without options keeps it; an
  /// utterance that is given options of its own uses those, as always.
  ///
  /// Returns whether there was speech to change right now.
  bool changeRate(double rate) =>
      _change((options) => options.copyWith(rate: rate));

  /// Changes the volume of speech from now on, from `0.0` to `1.0`. See
  /// [changeRate] for what it applies to.
  bool changeVolume(double volume) =>
      _change((options) => options.copyWith(volume: volume));

  /// Changes the pitch of speech from now on (`1.0` is normal). See
  /// [changeRate] for what it applies to.
  bool changePitch(double pitch) =>
      _change((options) => options.copyWith(pitch: pitch));

  /// Edits the [defaults] and the options of the utterance being spoken and
  /// of the speech waiting behind it. The voice stays, so nothing is looked
  /// up again.
  bool _change(SpeechOptions Function(SpeechOptions) edit) {
    defaults = edit(defaults);
    var changed = false;
    for (final waiting in _waiting) {
      if (!waiting._isSpeech) continue;
      waiting._options = edit(waiting._options);
      changed = true;
    }
    final utterance = _speaking;
    if (utterance != null) {
      utterance._options = edit(utterance._options);
      _reapply(utterance);
      changed = true;
    }
    return changed;
  }

  /// Makes changed options audible: speech continues from the current word
  /// as a new segment. A paused utterance stays paused and is sent again
  /// when it resumes.
  void _reapply(Utterance utterance) {
    if (_paused) {
      utterance._resendOnResume = true;
    } else {
      _restart(utterance, utterance._position);
    }
  }

  /// [options] with the app's [language] filled in, if they name neither a
  /// voice nor a language of their own.
  SpeechOptions _inAppLanguage(SpeechOptions options) {
    final appLanguage = language;
    if (appLanguage == null ||
        options.voice != null ||
        options.language != null) {
      return options;
    }
    return options.copyWith(language: appLanguage);
  }

  /// The active utterance if it is speech (not a file render or a silence).
  Utterance? get _speaking {
    final utterance = _active;
    return utterance != null && utterance._isSpeech ? utterance : null;
  }

  void _restart(Utterance utterance, int offset) {
    utterance._offset = min(max(offset, 0), utterance.text.length);
    utterance._position = utterance._offset;
    utterance._resendOnResume = false;
    utterance._held = false;
    if (_paused) {
      // A new segment starts speaking straight away.
      _paused = false;
      _emit(utterance, SpeechResumed(utterance.id));
    }
    _dispatch(utterance);
  }

  // -------------------------------------------------------------- voices

  /// Voices installed on the device, best quality first within a locale.
  ///
  /// Pass [language] (`en` or `en-US`) to filter. The list is read from the
  /// platform once and then reused; pass [refresh] to read it again, for
  /// example after the user installed a voice in the system settings. The
  /// returned list cannot be modified.
  ///
  /// Voices the engine offers but has not downloaded yet (Android) cannot
  /// speak, so they are left out unless [includeNotInstalled] is set; see
  /// [Voice.installed] and [languageStatus].
  Future<List<Voice>> voices({
    String? language,
    bool refresh = false,
    bool includeNotInstalled = false,
  }) async {
    final all = await _allVoices(refresh: refresh);
    if (language == null && includeNotInstalled) return all;
    return List<Voice>.unmodifiable(
      all.where(
        (v) =>
            (includeNotInstalled || v.installed) &&
            (language == null || v.speaks(language)),
      ),
    );
  }

  /// Every voice the platform reports, installed or not, sorted.
  Future<List<Voice>> _allVoices({bool refresh = false}) {
    if (refresh) {
      _voices = null;
      _settingsOpenedFor.clear();
    }
    return _voices ??= _loadVoices(refresh);
  }

  Future<List<Voice>> _loadVoices(bool refresh) async {
    try {
      final voices = await _platform.voices(refresh: refresh);
      return List<Voice>.unmodifiable(
        voices.toList()..sort((a, b) {
          final byLocale = a.locale.compareTo(b.locale);
          if (byLocale != 0) return byLocale;
          final byQuality = b.quality.index.compareTo(a.quality.index);
          if (byQuality != 0) return byQuality;
          return a.name.compareTo(b.name);
        }),
      );
    } catch (_) {
      _voices = null; // do not cache a failure
      rethrow;
    }
  }

  /// Distinct language tags that have at least one voice, sorted.
  Future<List<String>> languages() async {
    final tags = {for (final v in await voices()) v.locale}.toList()..sort();
    return tags;
  }

  /// Whether a voice for [language] is installed. The region is ignored, so
  /// `sr-RS` is available when any Serbian voice is.
  Future<bool> isLanguageAvailable(String language) async =>
      await languageStatus(language) == LanguageStatus.installed;

  /// Whether the device can speak [language] now, could after a download,
  /// or not at all. The region is ignored.
  Future<LanguageStatus> languageStatus(String language) async {
    final base = _baseLanguage(language);
    var status = LanguageStatus.unavailable;
    for (final voice in await _allVoices()) {
      if (!voice.speaks(base)) continue;
      if (voice.installed) return LanguageStatus.installed;
      status = LanguageStatus.downloadable;
    }
    return status;
  }

  /// The voice that reads the app's speech when an utterance names none:
  /// the voice of the app's [language], or of [language] if given.
  ///
  /// It is not the voice selected in the device's settings, which may well
  /// be in another language. Among the installed voices of the language, the
  /// one the system prefers is returned where the platform says which that
  /// is (Apple platforms keep one per language), and otherwise the best one.
  /// When the language has no voice but a related language has (see
  /// [relatedLanguages]), that voice is returned, because it is the one that
  /// would speak. Null if nothing suitable is installed.
  ///
  /// Only when the app has no [language] and none is given is there nothing
  /// to go by but the system's own choice, which is then returned.
  Future<Voice?> defaultVoice({String? language}) async {
    final wanted = language ?? this.language;
    var candidates = await voices(language: wanted);
    if (candidates.isEmpty && wanted != null) {
      // `sr-Latn-RS` has no voice listed under that exact tag; `sr` has.
      final base = _baseLanguage(wanted);
      candidates = await voices(language: base);
      if (candidates.isEmpty) {
        final all = await voices();
        for (final other in relatedLanguages[base] ?? const <String>[]) {
          for (final voice in all) {
            if (voice.speaks(other)) return voice;
          }
        }
        return null;
      }
    }
    final id = await _platform.defaultVoiceId(language: wanted);
    for (final voice in candidates) {
      if (voice.id == id) return voice;
    }
    return candidates.isEmpty ? null : candidates.first;
  }

  /// Takes the user to where voices are installed: the speech engine's
  /// "install voice data" screen on Android, Accessibility → Read & Speak
  /// (Spoken Content) on macOS, and Speech settings on Windows.
  ///
  /// Returns whether a screen was opened. It cannot be on iOS, web and Linux
  /// (see [canOpenVoiceSettings]); show [voiceInstallHint] there. Call
  /// `voices(refresh: true)` when the user comes back.
  Future<bool> openVoiceSettings() => _platform.openVoiceSettings();

  /// The speech engines installed on an Android device. Empty elsewhere.
  Future<List<SpeechEngineInfo>> engines() => _platform.engines();

  /// Switches Android to the speech engine with [id] (see [engines]).
  /// Whatever is being spoken is cancelled, and the voice list changes.
  /// Returns false on other platforms or if the engine could not be used.
  Future<bool> setEngine(String id) async {
    _drop();
    final ok = await _platform.setEngine(id);
    if (ok) _voices = null;
    return ok;
  }

  /// The volume speech is played at, from `0.0` to `1.0`: the media volume
  /// on Android, the output volume on iOS. Null on other platforms, where
  /// the app cannot read it.
  ///
  /// Silent mode does not mute speech, but a media volume of zero does.
  /// When that happens the utterance also reports [SpeechMuted].
  Future<double?> outputVolume() => _platform.outputVolume();

  /// Changes how speech interacts with the device's sound settings.
  ///
  /// Only the settings you pass change; the rest keep their current value
  /// (see [audioConfig] and [AudioConfig] for what each one does).
  ///
  /// You do not need to call this for speech to be heard in silent mode: by
  /// default the plugin speaks even when an iPhone's silent switch is on or
  /// an Android phone is set to silent or vibrate, and it lowers other apps'
  /// audio while it speaks.
  ///
  /// Does nothing on web, Windows and Linux. Takes effect from the next
  /// utterance.
  ///
  /// Throws a [TtsException] with code `background_not_set_up` if
  /// [AudioConfig.backgroundPlayback] is asked for in an app that has not
  /// declared it; the message says what to add.
  Future<void> configureAudio({
    bool? respectSilentMode,
    OtherAudio? otherAudio,
    bool? manageAudioSession,
    bool? showVolumePanelWhenMuted,
    bool? mediaControls,
    String? mediaTitle,
    bool? navigationGuidance,
    IosAudioSession? iosSession,
    bool? backgroundPlayback,
  }) async {
    final previous = _audio;
    _audio = _audio.copyWith(
      respectSilentMode: respectSilentMode,
      otherAudio: otherAudio,
      manageAudioSession: manageAudioSession,
      showVolumePanelWhenMuted: showVolumePanelWhenMuted,
      mediaControls: mediaControls,
      mediaTitle: mediaTitle,
      navigationGuidance: navigationGuidance,
      iosSession: iosSession,
      backgroundPlayback: backgroundPlayback,
    );
    _audioSent = true;
    try {
      await _platform.configureAudio(_audio);
    } on TtsException {
      // The platform refused (background reading that the app has not
      // declared, for example): what it has is still the previous setting.
      _audio = previous;
      rethrow;
    }
  }

  // ---------------------------------------------------------------- queue

  Utterance _create(
    String text,
    SpeechOptions options,
    String? path,
    Duration? silence,
  ) {
    return Utterance._('$_session-${_nextId++}', text, options, path, silence);
  }

  Utterance _submit(Utterance utterance, QueueMode mode) {
    _start();
    if (mode == QueueMode.flush && _drop()) {
      _ignore(_platform.stop());
    }
    _waiting.add(utterance);
    _pump();
    return utterance;
  }

  /// Subscribes to the platform on first use and tells it the audio
  /// behaviour, so the Dart defaults are the only defaults.
  void _start() {
    if (_platformEvents != null) return;
    _platformEvents = _platform.events.listen(
      _onPlatformEvent,
      onError: (Object _) {},
    );
    if (!_audioSent) {
      _audioSent = true;
      _ignore(_platform.configureAudio(_audio));
    }
  }

  /// Gives the next waiting utterance its turn, if nothing is active.
  void _pump() {
    if (_active != null || _waiting.isEmpty) return;
    final utterance = _waiting.removeFirst();
    _active = utterance;

    final silence = utterance.silence;
    if (silence != null) {
      _silenceLeft = silence;
      utterance._started = true;
      _emit(utterance, SpeechStarted(utterance.id));
      _runSilence(utterance);
      return;
    }
    _dispatch(utterance);
  }

  void _runSilence(Utterance utterance) {
    _silenceWatch
      ..reset()
      ..start();
    _silenceTimer = Timer(
      _silenceLeft,
      () => _finish(utterance, SpeechOutcome.completed),
    );
  }

  /// Hands [utterance] to the platform from its current offset, as a new
  /// segment that replaces whatever the platform was speaking.
  ///
  /// Two things may have to be found out first, each only once per
  /// utterance: which voice reads a language that was given without a
  /// voice, and which folder a file given without one goes into.
  void _dispatch(Utterance utterance) {
    final segment = ++utterance._segment;
    bool stillLive() =>
        identical(_active, utterance) && utterance._segment == segment;

    if (utterance._isSpeech &&
        utterance.text.substring(utterance._offset).trim().isEmpty) {
      // Nothing (left) to say. Engines disagree on what to report for empty
      // text, so it completes here, in its turn.
      scheduleMicrotask(() {
        if (stillLive()) _finish(utterance, SpeechOutcome.completed);
      });
      return;
    }

    final preparations = <Future<void>>[
      if (_needsVoiceLookup(utterance)) _resolveVoice(utterance),
      if (_needsFolder(utterance)) _resolveFolder(utterance),
    ];
    if (preparations.isEmpty) {
      _send(utterance);
      return;
    }
    Future.wait(preparations).then(
      (_) {
        if (stillLive()) _send(utterance);
      },
      onError: (Object e) {
        if (stillLive()) _fail(utterance, _wrap(e));
      },
    );
  }

  /// Languages whose voices are given Latin script: Serbian Cyrillic is
  /// converted for them. (Latin is correct for all three, so converting is
  /// safe even for a voice that could have read Cyrillic.)
  static const Set<String> _latinOnly = {'hr', 'bs', 'cnr'};

  bool _needsVoiceLookup(Utterance utterance) {
    final options = utterance._options;
    return !utterance._voiceResolved &&
        options.voice == null &&
        options.language != null &&
        options.voiceFallback != VoiceFallback.platformDefault;
  }

  /// Makes sure a voice exists for the language of [utterance], choosing a
  /// related one where that is allowed. Throws [VoiceUnavailableException].
  Future<void> _resolveVoice(Utterance utterance) async {
    final segment = utterance._segment;
    final substitute = await _findSubstitute(utterance);
    // While the voice list was being read the utterance may have been held
    // back, sent again or given other options. This answer was worked out
    // for what it was then; it must not be recorded against what it is now.
    if (utterance._segment != segment) return;
    utterance._voiceResolved = true;
    utterance._substituteVoice = substitute;
    utterance._transliterated =
        substitute != null &&
        _latinOnly.contains(_baseLanguage(substitute.locale)) &&
        containsCyrillic(utterance.text);
  }

  /// Decides which voice reads [utterance], whose options name a language
  /// but no voice. Returns null to let the platform pick (a voice for the
  /// language is installed, or the voice list cannot be trusted), or a voice
  /// of a related language to use instead. Throws
  /// [VoiceUnavailableException] when nothing suitable is installed.
  Future<Voice?> _findSubstitute(Utterance utterance) async {
    final options = utterance._options;
    final language = options.language!;
    final policy = options.voiceFallback;

    List<Voice>? all;
    try {
      all = await _allVoices();
    } on TtsException {
      all = null;
    }
    // Without a list to check against, let the platform try.
    if (all == null || all.isEmpty) return null;

    final base = _baseLanguage(language);
    var downloadable = false;
    for (final voice in all) {
      if (!voice.speaks(base)) continue;
      if (voice.installed) return null;
      downloadable = true;
    }

    // Installed voices of related languages, in the order they are tried.
    final related = <Voice>[
      for (final other in relatedLanguages[base] ?? const <String>[])
        for (final voice in all)
          if (voice.installed && voice.speaks(other)) voice,
    ];
    final substitute =
        policy == VoiceFallback.automatic ||
        (policy == VoiceFallback.askFirst && _relatedAllowed.contains(base));
    if (substitute && related.isNotEmpty) return related.first;

    // Nothing may or can stand in. The app is told, with what it needs to
    // offer the user a way forward: for askFirst, the related voices they
    // could agree to. Only if asked to does the plugin open the settings by
    // itself.
    final offered = policy == VoiceFallback.askFirst
        ? related
        : const <Voice>[];
    var settingsOpened = false;
    if (openSettingsWhenVoiceMissing &&
        offered.isEmpty &&
        _settingsOpenedFor.add(base)) {
      try {
        settingsOpened = await _platform.openVoiceSettings();
      } on TtsException {
        settingsOpened = false;
      }
    }
    throw VoiceUnavailableException(
      language,
      relatedVoices: List<Voice>.unmodifiable(offered),
      downloadable: downloadable,
      settingsOpened: settingsOpened,
      text: utterance.text,
      options: options,
    );
  }

  static bool _isFullPath(String path) =>
      path.contains('/') || path.contains(r'\');

  bool _needsFolder(Utterance utterance) {
    final path = utterance._filePath;
    return path != null && !_isFullPath(path);
  }

  /// Turns the bare file name of [utterance] into a full path in the app's
  /// own files folder.
  Future<void> _resolveFolder(Utterance utterance) async {
    final folder = await _platform.defaultOutputDirectory();
    if (folder == null) {
      throw const TtsException(
        'unsupported',
        'This platform has no default folder for audio files; pass a full '
            'path.',
      );
    }
    final separator = folder.contains(r'\') ? r'\' : '/';
    final name = utterance._filePath!;
    utterance._filePath = folder.endsWith(separator)
        ? '$folder$name'
        : '$folder$separator$name';
  }

  /// `sr-Latn-RS` and `sr_RS` are both `sr`.
  static String _baseLanguage(String tag) =>
      tag.split(RegExp('[-_]')).first.toLowerCase();

  void _send(Utterance utterance) {
    final segment = utterance._segment;
    var text = utterance._offset == 0
        ? utterance.text
        : utterance.text.substring(utterance._offset);
    utterance._spokenAs = null;
    if (utterance._transliterated) {
      final converted = serbianCyrillicToLatin(text);
      utterance._spokenAs = converted;
      text = converted.text;
    }
    final substitute = utterance._substituteVoice;
    final request = SpeechRequest(
      id: utterance._platformId,
      text: text,
      options: substitute == null
          ? utterance._options
          : utterance._options.copyWith(voice: substitute),
    );
    final path = utterance._filePath;
    final sent = path == null
        ? _platform.speak(request)
        : _platform.synthesizeToFile(request, path);
    sent.then(
      (_) {},
      onError: (Object e) {
        if (identical(_active, utterance) && utterance._segment == segment) {
          _fail(utterance, _wrap(e));
        }
      },
    );
  }

  void _onPlatformEvent(PlatformEvent event) {
    // Reports about utterances or segments that were stopped or replaced
    // arrive late from the engine; only the live segment counts.
    final utterance = _active;
    if (utterance == null || utterance._platformId != event.id) return;

    switch (event.type) {
      case PlatformEventType.started:
        if (utterance._started) return; // a later segment of the same text
        utterance._started = true;
        _emit(utterance, SpeechStarted(utterance.id));
      case PlatformEventType.word:
        var start = event.start ?? 0;
        var end = event.end ?? start;
        final spokenAs = utterance._spokenAs;
        if (spokenAs != null) {
          start = spokenAs.toOriginal(start);
          end = spokenAs.toOriginal(end);
        }
        final length = utterance.text.length;
        start = min(max(start + utterance._offset, 0), length);
        end = min(max(end + utterance._offset, start), length);
        utterance._position = start;
        _emit(
          utterance,
          SpeechWord(
            utterance.id,
            start: start,
            end: end,
            word: utterance.text.substring(start, end),
          ),
        );
      case PlatformEventType.muted:
        _emit(utterance, SpeechMuted(utterance.id));
      case PlatformEventType.paused:
        _paused = true;
        _emit(utterance, SpeechPaused(utterance.id));
      case PlatformEventType.resumed:
        _paused = false;
        _emit(utterance, SpeechResumed(utterance.id));
        if (utterance._resendOnResume) {
          // Speech was resumed from outside this class (the notification,
          // a headset button, the lock screen), so the platform has carried
          // on with the options it was given before the pause. Send the
          // rest again with the ones that were set meanwhile.
          _restart(utterance, utterance._position);
        }
      case PlatformEventType.completed:
        _finish(utterance, SpeechOutcome.completed);
      case PlatformEventType.cancelled:
        _finish(utterance, SpeechOutcome.cancelled);
      case PlatformEventType.failed:
        _fail(
          utterance,
          TtsException(
            'synthesis_failed',
            event.message ?? 'The speech engine reported an error.',
          ),
        );
    }
  }

  void _emit(Utterance utterance, SpeechEvent event) {
    utterance._controller.add(event);
    _events.add(event);
  }

  /// Ends the active utterance and moves on to the next one.
  void _finish(Utterance utterance, SpeechOutcome outcome) {
    if (!identical(_active, utterance)) return;
    _release();
    _close(utterance, outcome);
    _pump();
  }

  void _fail(Utterance utterance, TtsException error) {
    if (!identical(_active, utterance)) return;
    _release();
    final event = SpeechFailed(utterance.id, error);
    _events.add(event);
    utterance._end(event, error: error);
    _pump();
  }

  /// Clears everything that belongs to the active utterance.
  void _release() {
    _active = null;
    _paused = false;
    _silenceTimer?.cancel();
    _silenceTimer = null;
  }

  void _close(Utterance utterance, SpeechOutcome outcome) {
    final SpeechEvent event = outcome == SpeechOutcome.completed
        ? SpeechCompleted(utterance.id)
        : SpeechCancelled(utterance.id);
    // Queued on [events] before `done` completes, so that code awaiting
    // `done` runs after every listener has seen the last event.
    _events.add(event);
    utterance._end(event, outcome: outcome);
  }

  /// Cancels the active and waiting utterances without touching the
  /// platform. Returns whether the platform was busy with one of them.
  bool _drop() {
    final active = _active;
    final dropped = <Utterance>[?active, ..._waiting];
    _release();
    _waiting.clear();
    for (final utterance in dropped) {
      _close(utterance, SpeechOutcome.cancelled);
    }
    return active != null && active.silence == null;
  }

  static TtsException _wrap(Object error) =>
      error is TtsException ? error : TtsException('unknown', '$error');

  static void _ignore(Future<void> future) {
    future.then((_) {}, onError: (Object _) {});
  }
}
