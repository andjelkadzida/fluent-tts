import 'package:flutter/foundation.dart';

import 'method_channel_tts.dart';
import 'models.dart';

/// What a platform can report about the utterance it is handling.
enum PlatformEventType {
  started,
  word,
  muted,
  paused,
  resumed,
  completed,
  cancelled,
  failed,
}

/// One report from a platform about the utterance with [id].
@immutable
class PlatformEvent {
  const PlatformEvent(
    this.type,
    this.id, {
    this.start,
    this.end,
    this.message,
  });

  final PlatformEventType type;
  final String id;

  /// UTF-16 offsets into the utterance's text, for [PlatformEventType.word].
  final int? start;
  final int? end;

  /// Human-readable detail, for [PlatformEventType.failed].
  final String? message;
}

/// One utterance for a platform to speak or render.
@immutable
class SpeechRequest {
  const SpeechRequest({
    required this.id,
    required this.text,
    this.options = const SpeechOptions(),
  });

  final String id;
  final String text;
  final SpeechOptions options;
}

/// The contract every platform implementation fulfils.
///
/// A platform handles **one utterance at a time** and keeps no queue: the
/// queue, the flush/add logic and the bookkeeping live once, in Dart, in
/// `FluentTts`. That keeps six platforms behaving the same and lets the whole
/// plugin be tested, or faked in an app's own tests, without any native code:
///
/// ```dart
/// TtsPlatform.instance = MyFakeTtsPlatform();
/// ```
///
/// Failures are reported by throwing [TtsException].
abstract class TtsPlatform {
  /// The implementation in use. Defaults to the method-channel one that
  /// talks to iOS, macOS, Android, Windows and Linux; the web implementation
  /// replaces it when it registers.
  static TtsPlatform instance = MethodChannelTts();

  /// Reports about utterances, in order. May include reports about an
  /// utterance that has already been replaced; `FluentTts` drops those.
  Stream<PlatformEvent> get events;

  /// Starts speaking [request] now, replacing anything in progress.
  ///
  /// Completes when the utterance has been handed to the engine, not when it
  /// has been spoken; that is reported through [events].
  Future<void> speak(SpeechRequest request);

  /// Like [speak], but renders into the audio file at [path].
  Future<void> synthesizeToFile(SpeechRequest request, String path);

  /// Stops whatever is in progress.
  Future<void> stop();

  /// Pauses the utterance in progress; false if nothing could be paused.
  Future<bool> pause();

  /// Continues a paused utterance; false if nothing was paused.
  Future<bool> resume();

  /// Installed voices, in any order. [refresh] bypasses platform caches.
  Future<List<Voice>> voices({bool refresh = false});

  /// Output volume from 0.0 to 1.0, or null where it cannot be read.
  Future<double?> outputVolume();

  /// Applies [config]. Platforms without the concept do nothing.
  Future<void> configureAudio(AudioConfig config);

  /// Opens the system screen where voices are installed, if the platform
  /// has one the app can open. Returns whether something was opened.
  Future<bool> openVoiceSettings() async => false;

  /// Speech engines the user can choose between. Only Android has several.
  Future<List<SpeechEngineInfo>> engines() async => const <SpeechEngineInfo>[];

  /// Switches to the engine with [id]. Returns false where not supported.
  Future<bool> setEngine(String id) async => false;

  /// Id of the voice the system would use by default, for [language] where
  /// the platform keeps a default per language. Null if it cannot say.
  Future<String?> defaultVoiceId({String? language}) async => null;

  /// A folder the app may write audio files to, for file renders that were
  /// given only a file name. Null where there is no such folder.
  Future<String?> defaultOutputDirectory() async => null;
}
