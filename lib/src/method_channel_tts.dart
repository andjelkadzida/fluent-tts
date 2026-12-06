import 'package:flutter/services.dart';

import 'models.dart';
import 'platform.dart';

/// [TtsPlatform] for iOS, macOS, Android, Windows and Linux.
///
/// The wire format is described in `doc/PROTOCOL.md`; this class is the only
/// Dart code that knows it.
class MethodChannelTts extends TtsPlatform {
  static const MethodChannel _methods = MethodChannel('fluent_tts/methods');
  static const EventChannel _eventChannel = EventChannel('fluent_tts/events');

  static const Map<String, PlatformEventType> _eventTypes = {
    'start': PlatformEventType.started,
    'progress': PlatformEventType.word,
    'muted': PlatformEventType.muted,
    'pause': PlatformEventType.paused,
    'resume': PlatformEventType.resumed,
    'done': PlatformEventType.completed,
    'cancel': PlatformEventType.cancelled,
    'error': PlatformEventType.failed,
  };

  @override
  late final Stream<PlatformEvent> events = _eventChannel
      .receiveBroadcastStream()
      .map(_decode)
      .where((event) => event != null)
      .cast<PlatformEvent>();

  static PlatformEvent? _decode(Object? raw) {
    if (raw is! Map) return null;
    final type = _eventTypes[raw['type']];
    final id = raw['id'];
    if (type == null || id is! String) {
      assert(() {
        // A typo in one of the native implementations would otherwise drop
        // events without a trace.
        // ignore: avoid_print
        print('fluent_tts: ignoring malformed platform event $raw');
        return true;
      }());
      return null;
    }
    return PlatformEvent(
      type,
      id,
      start: (raw['start'] as num?)?.toInt(),
      end: (raw['end'] as num?)?.toInt(),
      message: raw['message'] as String?,
    );
  }

  @override
  Future<void> speak(SpeechRequest request) =>
      _invoke<void>('speak', _encode(request));

  @override
  Future<void> synthesizeToFile(SpeechRequest request, String path) =>
      _invoke<void>('synthesizeToFile', _encode(request)..['path'] = path);

  @override
  Future<void> stop() => _invoke<void>('stop');

  @override
  Future<bool> pause() async => await _invoke<bool>('pause') ?? false;

  @override
  Future<bool> resume() async => await _invoke<bool>('resume') ?? false;

  @override
  Future<List<Voice>> voices({bool refresh = false}) async {
    final raw = await _invoke<List<Object?>>('getVoices', <String, Object?>{
      'refresh': refresh,
    });
    return <Voice>[
      for (final item in raw ?? const <Object?>[])
        if (item is Map && item['id'] is String) Voice.fromMap(item),
    ];
  }

  @override
  Future<double?> outputVolume() async =>
      (await _invoke<num>('getOutputVolume'))?.toDouble();

  @override
  Future<void> configureAudio(AudioConfig config) =>
      _invoke<void>('configureAudio', config.toMap());

  @override
  Future<bool> openVoiceSettings() async {
    try {
      return await _invoke<bool>('openVoiceSettings') ?? false;
    } on TtsException {
      return false; // this platform has no such screen
    }
  }

  @override
  Future<List<SpeechEngineInfo>> engines() async {
    try {
      final raw = await _invoke<List<Object?>>('getEngines');
      return <SpeechEngineInfo>[
        for (final item in raw ?? const <Object?>[])
          if (item is Map && item['id'] is String)
            SpeechEngineInfo(
              id: item['id'] as String,
              name: (item['name'] as String?) ?? item['id'] as String,
              isDefault: item['isDefault'] == true,
            ),
      ];
    } on TtsException {
      return const <SpeechEngineInfo>[]; // only Android has engines
    }
  }

  @override
  Future<bool> setEngine(String id) async {
    try {
      return await _invoke<bool>('setEngine', <String, Object?>{'id': id}) ??
          false;
    } on TtsException {
      return false;
    }
  }

  @override
  Future<String?> defaultVoiceId({String? language}) async {
    try {
      return await _invoke<String>('getDefaultVoice', <String, Object?>{
        'language': language,
      });
    } on TtsException {
      return null; // this platform cannot say
    }
  }

  @override
  Future<String?> defaultOutputDirectory() async {
    try {
      return await _invoke<String>('getOutputDirectory');
    } on TtsException {
      return null;
    }
  }

  static Map<String, Object?> _encode(SpeechRequest request) => {
    'id': request.id,
    'text': request.text,
    ...request.options.toMap(),
  };

  static Future<T?> _invoke<T>(String method, [Object? arguments]) async {
    try {
      return await _methods.invokeMethod<T>(method, arguments);
    } on PlatformException catch (e) {
      throw TtsException(e.code, e.message ?? 'Platform error.');
    } on MissingPluginException {
      throw const TtsException(
        'unsupported_platform',
        'fluent_tts has no implementation for this platform.',
      );
    }
  }
}
