/// A stand-in for the `flutter_tts` package, for apps that want to switch to
/// fluent_tts without rewriting their speech code first.
///
/// Replace
///
/// ```dart
/// import 'package:flutter_tts/flutter_tts.dart';
/// ```
///
/// with
///
/// ```dart
/// import 'package:fluent_tts/flutter_tts_compat.dart';
/// ```
///
/// and the usual `FlutterTts()` calls keep working: `speak`, `stop`, `pause`,
/// the `set…` methods, `getVoices`, `getLanguages`, the handlers, queue mode
/// and `awaitSpeakCompletion`.
///
/// It covers the commonly used part of that API, not all of it. The iOS
/// audio-category methods are not here because fluent_tts handles silent
/// mode and other apps' audio by itself (see `FluentTts.configureAudio`).
/// New code should use `FluentTts` directly.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'fluent_tts.dart';

/// Mirrors the main class of the `flutter_tts` package on top of
/// [FluentTts].
class FlutterTts {
  FlutterTts() {
    _subscription = _tts.events.listen(_onEvent);
  }

  final FluentTts _tts = FluentTts();
  late final StreamSubscription<SpeechEvent> _subscription;

  // Utterances this object started, with their text, so that events of other
  // speech (and of the pauses made by [setSilence]) do not reach the handlers.
  final Map<String, String> _mine = <String, String>{};

  String? _language;
  Voice? _voice;
  double _rate = 1.0;
  double _pitch = 1.0;
  double _volume = 1.0;
  QueueMode _queueMode = QueueMode.flush;
  Duration _silence = Duration.zero;
  bool _awaitSpeak = false;
  bool _awaitSynth = false;

  void Function()? _onStart;
  void Function()? _onComplete;
  void Function()? _onCancel;
  void Function()? _onPause;
  void Function()? _onContinue;
  void Function(dynamic message)? _onError;
  void Function(String text, int start, int end, String word)? _onProgress;

  // ------------------------------------------------------------ speaking

  /// Speaks [text]. Returns 1 when it was accepted (or, with
  /// [awaitSpeakCompletion], when it has been spoken) and 0 if it failed.
  Future<dynamic> speak(String text, {bool focus = false}) async {
    var mode = _queueMode;
    if (_silence > Duration.zero) {
      _tts.silence(_silence, mode: mode);
      mode = QueueMode.add;
    }
    final utterance = _tts.speak(text, options: _options(), mode: mode);
    _mine[utterance.id] = text;
    if (!_awaitSpeak) return 1;
    try {
      await utterance.done;
      return 1;
    } on TtsException {
      return 0;
    }
  }

  /// Renders [text] to an audio file. [fileName] is a full path, or just a
  /// file name, which is then saved in the app's own files folder.
  Future<dynamic> synthesizeToFile(
    String text,
    String fileName, [
    bool isFullPath = false,
  ]) async {
    final utterance = _tts.synthesizeToFile(
      text,
      fileName,
      options: _options(),
    );
    if (!_awaitSynth) return 1;
    try {
      await utterance.done;
      return 1;
    } on TtsException {
      return 0;
    }
  }

  Future<dynamic> stop() async {
    await _tts.stop();
    return 1;
  }

  Future<dynamic> pause() async => await _tts.pause() ? 1 : 0;

  /// Not part of flutter_tts, where a paused utterance is continued by
  /// calling `speak` again; with fluent_tts, call this instead.
  Future<dynamic> resume() async => await _tts.resume() ? 1 : 0;

  // ------------------------------------------------------------ settings

  Future<dynamic> setLanguage(String language) async {
    _language = language;
    _voice = null; // as in flutter_tts, a language resets the chosen voice
    return 1;
  }

  /// [rate] uses flutter_tts's scale, which differs by platform: 0.5 is
  /// normal speed on Android, iOS and macOS, and 1.0 is normal on web and
  /// Windows.
  Future<dynamic> setSpeechRate(double rate) async {
    final direct = kIsWeb || defaultTargetPlatform == TargetPlatform.windows;
    _rate = (direct ? rate : rate * 2).clamp(0.1, 3.0).toDouble();
    return 1;
  }

  Future<dynamic> setVolume(double volume) async {
    _volume = volume.clamp(0.0, 1.0).toDouble();
    return 1;
  }

  Future<dynamic> setPitch(double pitch) async {
    _pitch = pitch.clamp(0.5, 2.0).toDouble();
    return 1;
  }

  /// Selects the voice with this `name` (and `locale`, if given), as
  /// returned by [getVoices]. Returns 0 if there is no such voice.
  Future<dynamic> setVoice(Map<String, String> voice) async {
    final name = voice['name'];
    final locale = voice['locale'];
    for (final candidate in await _tts.voices()) {
      final nameMatches = candidate.name == name || candidate.id == name;
      if (nameMatches && (locale == null || candidate.locale == locale)) {
        _voice = candidate;
        return 1;
      }
    }
    return 0;
  }

  /// 0 replaces what is being spoken, 1 queues behind it.
  Future<dynamic> setQueueMode(int mode) async {
    _queueMode = mode == 1 ? QueueMode.add : QueueMode.flush;
    return 1;
  }

  /// A pause of this many milliseconds before each following `speak`.
  Future<dynamic> setSilence(int timems) async {
    _silence = Duration(milliseconds: timems < 0 ? 0 : timems);
    return 1;
  }

  Future<dynamic> awaitSpeakCompletion(bool awaitCompletion) async {
    _awaitSpeak = awaitCompletion;
    return 1;
  }

  Future<dynamic> awaitSynthCompletion(bool awaitCompletion) async {
    _awaitSynth = awaitCompletion;
    return 1;
  }

  /// Accepted and ignored: fluent_tts always manages the audio session.
  Future<dynamic> setSharedInstance(bool sharedSession) async => 1;

  Future<dynamic> setEngine(String engine) async =>
      await _tts.setEngine(engine) ? 1 : 0;

  // ------------------------------------------------------------- queries

  /// Language tags with at least one voice, for example `["en-US", "hr-HR"]`.
  Future<dynamic> get getLanguages async => _tts.languages();

  /// Voices as maps with `name` and `locale`, as flutter_tts returns them.
  Future<dynamic> get getVoices async => <Map<String, String>>[
    for (final voice in await _tts.voices())
      {'name': voice.name, 'locale': voice.locale},
  ];

  /// Package names of the installed Android speech engines.
  Future<dynamic> get getEngines async => <String>[
    for (final engine in await _tts.engines()) engine.id,
  ];

  Future<dynamic> isLanguageAvailable(String language) =>
      _tts.isLanguageAvailable(language);

  // ------------------------------------------------------------ handlers

  void setStartHandler(void Function() callback) => _onStart = callback;

  void setCompletionHandler(void Function() callback) => _onComplete = callback;

  void setCancelHandler(void Function() callback) => _onCancel = callback;

  void setPauseHandler(void Function() callback) => _onPause = callback;

  void setContinueHandler(void Function() callback) => _onContinue = callback;

  void setErrorHandler(void Function(dynamic message) handler) =>
      _onError = handler;

  void setProgressHandler(
    void Function(String text, int start, int end, String word) handler,
  ) => _onProgress = handler;

  /// Stops listening to speech events. Call when the object is no longer
  /// needed.
  Future<void> dispose() => _subscription.cancel();

  SpeechOptions _options() => SpeechOptions(
    voice: _voice,
    language: _language,
    rate: _rate,
    pitch: _pitch,
    volume: _volume,
    // flutter_tts hands the text to the platform whatever is installed.
    voiceFallback: VoiceFallback.platformDefault,
  );

  void _onEvent(SpeechEvent event) {
    final id = event.utteranceId;
    final text = _mine[id];
    if (text == null) return;
    switch (event) {
      case SpeechStarted():
        _onStart?.call();
      case SpeechWord():
        _onProgress?.call(text, event.start, event.end, event.word);
      case SpeechMuted():
        break; // flutter_tts has no such notification
      case SpeechPaused():
        _onPause?.call();
      case SpeechResumed():
        _onContinue?.call();
      case SpeechCompleted():
        _mine.remove(id);
        _onComplete?.call();
      case SpeechCancelled():
        _mine.remove(id);
        _onCancel?.call();
      case SpeechFailed(:final error):
        _mine.remove(id);
        _onError?.call(error.message);
    }
  }
}
