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
/// and the `FlutterTts()` calls keep working: `speak`, `stop`, `pause`, the
/// `set…` methods, the `get…` and `is…` queries, the handlers, queue mode,
/// `awaitSpeakCompletion`, and the iOS audio-category and Android
/// navigation calls with their enums.
///
/// Two things differ from flutter_tts. A paused utterance is continued with
/// [FlutterTts.resume] instead of a second `speak`. And the calls that only
/// existed to work around platform behaviour (`setSharedInstance`,
/// `autoStopSharedSession`) are accepted and do nothing, because fluent_tts
/// handles silent mode and other apps' audio by itself.
///
/// New code should use `FluentTts` directly.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'fluent_tts.dart';

/// As in flutter_tts.
typedef ErrorHandler = void Function(dynamic message);

/// As in flutter_tts.
typedef ProgressHandler =
    void Function(String text, int start, int end, String word);

/// As in flutter_tts: the platform a [SpeechRateValidRange] is for.
enum TextToSpeechPlatform { android, ios }

/// As in flutter_tts: the iOS audio session category for
/// [FlutterTts.setIosAudioCategory].
enum IosTextToSpeechAudioCategory {
  ambientSolo,
  ambient,
  playback,
  playAndRecord,
}

/// As in flutter_tts: the iOS audio session mode for
/// [FlutterTts.setIosAudioCategory].
enum IosTextToSpeechAudioMode {
  defaultMode,
  gameChat,
  measurement,
  moviePlayback,
  spokenAudio,
  videoChat,
  videoRecording,
  voiceChat,
  voicePrompt,
}

/// As in flutter_tts: the iOS audio session options for
/// [FlutterTts.setIosAudioCategory].
enum IosTextToSpeechAudioCategoryOptions {
  mixWithOthers,
  duckOthers,
  interruptSpokenAudioAndMixWithOthers,
  allowBluetooth,
  allowBluetoothA2DP,
  allowAirPlay,
  defaultToSpeaker,
}

/// As in flutter_tts: the values [FlutterTts.setSpeechRate] accepts.
class SpeechRateValidRange {
  SpeechRateValidRange(this.min, this.normal, this.max, this.platform);

  final double min;
  final double normal;
  final double max;
  final TextToSpeechPlatform platform;
}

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
  ErrorHandler? _onError;
  ProgressHandler? _onProgress;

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
  /// returned by [getVoices], or the voice with this `identifier`. Returns 0
  /// if there is no such voice.
  Future<dynamic> setVoice(Map<String, String> voice) async {
    final identifier = voice['identifier'];
    final name = voice['name'];
    final locale = voice['locale'];
    final voices = await _tts.voices();
    if (identifier != null) {
      for (final candidate in voices) {
        if (candidate.id == identifier) {
          _voice = candidate;
          return 1;
        }
      }
    }
    for (final candidate in voices) {
      final nameMatches = candidate.name == name || candidate.id == name;
      if (nameMatches && (locale == null || candidate.locale == locale)) {
        _voice = candidate;
        return 1;
      }
    }
    return 0;
  }

  /// Goes back to the default voice of the language.
  Future<dynamic> clearVoice() async {
    _voice = null;
    return 1;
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

  /// Accepted and ignored: fluent_tts releases the audio session by itself
  /// whenever speech ends.
  Future<dynamic> autoStopSharedSession(bool autoStop) async => 1;

  /// Sets the iOS audio session, which fluent_tts then leaves alone. Does
  /// nothing on other platforms, as in flutter_tts.
  Future<dynamic> setIosAudioCategory(
    IosTextToSpeechAudioCategory category,
    List<IosTextToSpeechAudioCategoryOptions> options, [
    IosTextToSpeechAudioMode mode = IosTextToSpeechAudioMode.defaultMode,
  ]) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return null;
    const categories = <IosTextToSpeechAudioCategory, IosAudioCategory>{
      IosTextToSpeechAudioCategory.ambientSolo: IosAudioCategory.soloAmbient,
      IosTextToSpeechAudioCategory.ambient: IosAudioCategory.ambient,
      IosTextToSpeechAudioCategory.playback: IosAudioCategory.playback,
      IosTextToSpeechAudioCategory.playAndRecord:
          IosAudioCategory.playAndRecord,
    };
    const modes = <IosTextToSpeechAudioMode, IosAudioMode>{
      IosTextToSpeechAudioMode.defaultMode: IosAudioMode.standard,
      IosTextToSpeechAudioMode.gameChat: IosAudioMode.gameChat,
      IosTextToSpeechAudioMode.measurement: IosAudioMode.measurement,
      IosTextToSpeechAudioMode.moviePlayback: IosAudioMode.moviePlayback,
      IosTextToSpeechAudioMode.spokenAudio: IosAudioMode.spokenAudio,
      IosTextToSpeechAudioMode.videoChat: IosAudioMode.videoChat,
      IosTextToSpeechAudioMode.videoRecording: IosAudioMode.videoRecording,
      IosTextToSpeechAudioMode.voiceChat: IosAudioMode.voiceChat,
      IosTextToSpeechAudioMode.voicePrompt: IosAudioMode.voicePrompt,
    };
    const choices =
        <IosTextToSpeechAudioCategoryOptions, IosAudioOption>{
          IosTextToSpeechAudioCategoryOptions.mixWithOthers:
              IosAudioOption.mixWithOthers,
          IosTextToSpeechAudioCategoryOptions.duckOthers:
              IosAudioOption.duckOthers,
          IosTextToSpeechAudioCategoryOptions
                  .interruptSpokenAudioAndMixWithOthers:
              IosAudioOption.interruptSpokenAudioAndMixWithOthers,
          IosTextToSpeechAudioCategoryOptions.allowBluetooth:
              IosAudioOption.allowBluetooth,
          IosTextToSpeechAudioCategoryOptions.allowBluetoothA2DP:
              IosAudioOption.allowBluetoothA2DP,
          IosTextToSpeechAudioCategoryOptions.allowAirPlay:
              IosAudioOption.allowAirPlay,
          IosTextToSpeechAudioCategoryOptions.defaultToSpeaker:
              IosAudioOption.defaultToSpeaker,
        };
    await _tts.configureAudio(
      iosSession: IosAudioSession(
        category: categories[category]!,
        options: {for (final option in options) choices[option]!},
        mode: modes[mode]!,
      ),
    );
    return 1;
  }

  /// Routes speech as turn-by-turn navigation guidance (Android).
  Future<void> setAudioAttributesForNavigation() =>
      _tts.configureAudio(navigationGuidance: true);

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

  /// Package name of the Android speech engine the system uses by default,
  /// or null where engines cannot be chosen.
  Future<dynamic> get getDefaultEngine async {
    for (final engine in await _tts.engines()) {
      if (engine.isDefault) return engine.id;
    }
    return null;
  }

  /// The system's default voice as a map with `name` and `locale`, or null
  /// if there is none.
  Future<dynamic> get getDefaultVoice async {
    final voice = await _tts.defaultVoice(language: _language);
    if (voice == null) return null;
    return <String, String>{'name': voice.name, 'locale': voice.locale};
  }

  Future<dynamic> isLanguageAvailable(String language) =>
      _tts.isLanguageAvailable(language);

  /// Whether a voice for [language] is on the device and ready, as opposed
  /// to one that still has to be downloaded.
  Future<dynamic> isLanguageInstalled(String language) async =>
      await _tts.languageStatus(language) == LanguageStatus.installed;

  /// [isLanguageInstalled] for each of [languages].
  Future<dynamic> areLanguagesInstalled(List<String> languages) async =>
      <String, bool>{
        for (final language in languages)
          language:
              await _tts.languageStatus(language) == LanguageStatus.installed,
      };

  /// The longest text Android's engine takes in one piece, and null on the
  /// other platforms. fluent_tts splits longer texts by itself, so there is
  /// no need to cut text to this length.
  Future<int?> get getMaxSpeechInputLength async =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android ? 4000 : null;

  /// The values [setSpeechRate] accepts on this platform, on flutter_tts's
  /// scale.
  Future<SpeechRateValidRange> get getSpeechRateValidRange async {
    final apple =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.macOS);
    final direct = kIsWeb || defaultTargetPlatform == TargetPlatform.windows;
    final platform = apple
        ? TextToSpeechPlatform.ios
        : TextToSpeechPlatform.android;
    return direct
        ? SpeechRateValidRange(0.1, 1.0, 3.0, platform)
        : SpeechRateValidRange(0.05, 0.5, 1.5, platform);
  }

  // ------------------------------------------------------------ handlers

  void setStartHandler(void Function() callback) => _onStart = callback;

  void setCompletionHandler(void Function() callback) => _onComplete = callback;

  void setCancelHandler(void Function() callback) => _onCancel = callback;

  void setPauseHandler(void Function() callback) => _onPause = callback;

  void setContinueHandler(void Function() callback) => _onContinue = callback;

  void setErrorHandler(ErrorHandler handler) => _onError = handler;

  void setProgressHandler(ProgressHandler handler) => _onProgress = handler;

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
