import 'dart:async';

import 'package:fluent_tts/fluent_tts.dart';

/// A platform that records what it is asked and reports what the test says.
class FakeTts extends TtsPlatform {
  final StreamController<PlatformEvent> _controller =
      StreamController<PlatformEvent>.broadcast(sync: true);

  /// Every call, in order, as `method` or `method:text`.
  final List<String> log = <String>[];
  final List<SpeechRequest> requests = <SpeechRequest>[];
  final List<String> paths = <String>[];
  AudioConfig? config;
  TtsException? speakError;
  List<Voice> installed = const <Voice>[];
  String? systemDefaultVoice;
  String? outputDirectory = '/files';

  void emit(
    PlatformEventType type,
    String id, {
    int? start,
    int? end,
    String? message,
  }) {
    _controller.add(
      PlatformEvent(type, id, start: start, end: end, message: message),
    );
  }

  @override
  Stream<PlatformEvent> get events => _controller.stream;

  @override
  Future<void> speak(SpeechRequest request) async {
    log.add('speak:${request.text}');
    final error = speakError;
    if (error != null) throw error;
    requests.add(request);
  }

  @override
  Future<void> synthesizeToFile(SpeechRequest request, String path) async {
    log.add('file:${request.text}');
    requests.add(request);
    paths.add(path);
  }

  @override
  Future<void> stop() async => log.add('stop');

  @override
  Future<bool> pause() async {
    log.add('pause');
    return true;
  }

  @override
  Future<bool> resume() async {
    log.add('resume');
    return true;
  }

  /// When set, [voices] does not answer until this completes, so that a
  /// test can act while the voice list is still being read.
  Completer<void>? voicesGate;

  @override
  Future<List<Voice>> voices({bool refresh = false}) async {
    log.add('voices');
    await voicesGate?.future;
    return installed;
  }

  @override
  Future<bool> openVoiceSettings() async {
    log.add('openVoiceSettings');
    return true;
  }

  @override
  Future<String?> defaultVoiceId({String? language}) async =>
      systemDefaultVoice;

  @override
  Future<String?> defaultOutputDirectory() async => outputDirectory;

  @override
  Future<double?> outputVolume() async => 0.5;

  /// Set to make [configureAudio] refuse, as a platform does when the app
  /// asks for something it has not declared.
  TtsException? configureError;

  @override
  Future<void> configureAudio(AudioConfig config) async {
    log.add('configureAudio');
    final error = configureError;
    if (error != null) throw error;
    this.config = config;
  }
}
