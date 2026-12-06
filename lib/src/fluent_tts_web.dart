import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter_web_plugins/flutter_web_plugins.dart';
import 'package:web/web.dart' as web;

import 'models.dart';
import 'platform.dart';
import 'text_chunks.dart';

/// [TtsPlatform] for the web, built on the browser's Web Speech API.
class FluentTtsWeb extends TtsPlatform {
  /// Called by Flutter's generated plugin registrant.
  static void registerWith(Registrar registrar) {
    TtsPlatform.instance = FluentTtsWeb();
  }

  final StreamController<PlatformEvent> _events =
      StreamController<PlatformEvent>.broadcast();

  // Browsers can garbage-collect an utterance that is still speaking, which
  // silently drops its events. Holding a reference here prevents that, so
  // the field is written but deliberately never read.
  // ignore: unused_field
  web.SpeechSynthesisUtterance? _live;

  /// The request being spoken.
  _Job? _job;

  Map<String, web.SpeechSynthesisVoice>? _voiceByUri;

  // Whether the browser has speech synthesis; checked once.
  late final bool _supported = web.window.has('speechSynthesis');

  @override
  Stream<PlatformEvent> get events => _events.stream;

  web.SpeechSynthesis get _synth {
    if (!_supported) {
      throw const TtsException(
        'engine_unavailable',
        'This browser does not support speech synthesis.',
      );
    }
    return web.window.speechSynthesis;
  }

  @override
  Future<void> speak(SpeechRequest request) async {
    final synth = _synth;
    synth.cancel(); // one utterance at a time; the queue lives in Dart
    synth.resume(); // a paused browser would otherwise hold the new one back
    final job = _Job(
      request,
      splitForSpeech(request.text, _chunkLimit(request.options.rate)),
    );
    _job = job;
    _speakChunk(synth, job);
  }

  /// How many characters to hand the browser at once.
  ///
  /// Desktop Chrome silently cuts an utterance off after roughly fifteen
  /// seconds with some voices. Pieces of about ten seconds stay clear of
  /// that at any speed.
  static int _chunkLimit(double rate) =>
      (160 * rate.clamp(0.1, 3.0)).round().clamp(80, 300).toInt();

  /// Speaks the current piece of [job] and chains to the next one.
  void _speakChunk(web.SpeechSynthesis synth, _Job job) {
    final request = job.request;
    final id = request.id;
    final text = request.text;
    final options = request.options;
    final (chunkStart, chunkEnd) = job.chunks[job.index];

    final utterance = web.SpeechSynthesisUtterance(
      text.substring(chunkStart, chunkEnd),
    );
    final voice = options.voice;
    if (voice != null) {
      final found = _findVoice(voice.id);
      if (found != null) utterance.voice = found;
    }
    final language = options.language ?? voice?.locale;
    if (language != null) utterance.lang = language;
    // The browser scale already has 1.0 as normal speed and pitch.
    utterance.rate = options.rate.clamp(0.1, 3.0).toDouble();
    utterance.pitch = options.pitch.clamp(0.5, 2.0).toDouble();
    utterance.volume = options.volume.clamp(0.0, 1.0).toDouble();

    // Events of a job that was stopped or replaced arrive late; drop them.
    bool live() => identical(_job, job);

    void send(PlatformEventType type, {int? start, int? end, String? message}) {
      _events.add(
        PlatformEvent(type, id, start: start, end: end, message: message),
      );
    }

    utterance.onstart = ((web.Event _) {
      if (!live() || job.started) return;
      job.started = true;
      send(PlatformEventType.started);
    }).toJS;
    utterance.onpause = ((web.Event _) {
      if (live()) send(PlatformEventType.paused);
    }).toJS;
    utterance.onresume = ((web.Event _) {
      if (live()) send(PlatformEventType.resumed);
    }).toJS;
    utterance.onend = ((web.Event _) {
      if (!live()) return;
      job.index++;
      if (job.index < job.chunks.length) {
        _speakChunk(synth, job);
      } else {
        _job = null;
        _live = null;
        send(PlatformEventType.completed);
      }
    }).toJS;
    utterance.onerror = ((web.SpeechSynthesisErrorEvent event) {
      if (!live()) return;
      _job = null;
      _live = null;
      final code = event.error;
      if (code == 'canceled' || code == 'interrupted') {
        send(PlatformEventType.cancelled);
      } else {
        send(
          PlatformEventType.failed,
          message: code == 'not-allowed'
              ? 'The browser blocked speech: it is only allowed after the '
                    'user has interacted with the page.'
              : 'Speech synthesis failed: $code',
        );
      }
    }).toJS;
    utterance.onboundary = ((web.SpeechSynthesisEvent event) {
      if (!live() || event.name != 'word') return;
      // Offsets are relative to this piece; report them for the whole text.
      // Not every browser reports the word length, so the end is found here.
      final start = chunkStart + event.charIndex;
      if (start < chunkStart || start >= chunkEnd) return;
      var end = start;
      while (end < chunkEnd && text[end].trim().isNotEmpty) {
        end++;
      }
      send(PlatformEventType.word, start: start, end: end);
    }).toJS;

    _live = utterance;
    synth.speak(utterance);
  }

  @override
  Future<void> synthesizeToFile(SpeechRequest request, String path) async {
    throw const TtsException(
      'unsupported',
      'Synthesis to a file is not available in browsers.',
    );
  }

  @override
  Future<void> stop() async {
    if (!_supported) return;
    _job = null;
    _live = null;
    _synth.cancel();
  }

  @override
  Future<bool> pause() async {
    final synth = _synth;
    if (!synth.speaking || synth.paused) return false;
    synth.pause();
    return true;
  }

  @override
  Future<bool> resume() async {
    final synth = _synth;
    if (!synth.paused) return false;
    synth.resume();
    return true;
  }

  @override
  Future<List<Voice>> voices({bool refresh = false}) async {
    final synth = _synth;
    _voiceByUri = null; // the list is being re-read; rebuild on next lookup
    var voices = synth.getVoices().toDart;
    if (voices.isEmpty) {
      // Most browsers load voices asynchronously; wait briefly for them.
      final loaded = Completer<void>();
      synth.addEventListener(
        'voiceschanged',
        ((web.Event _) {
          if (!loaded.isCompleted) loaded.complete();
        }).toJS,
        web.AddEventListenerOptions(once: true),
      );
      await loaded.future.timeout(const Duration(seconds: 2), onTimeout: () {});
      voices = synth.getVoices().toDart;
    }
    return <Voice>[
      for (final voice in voices)
        Voice(
          id: voice.voiceURI,
          name: voice.name,
          locale: voice.lang.replaceAll('_', '-'),
          requiresNetwork: !voice.localService,
        ),
    ];
  }

  @override
  Future<String?> defaultVoiceId({String? language}) async {
    if (!_supported) return null;
    for (final voice in _synth.getVoices().toDart) {
      if (voice.default_) return voice.voiceURI;
    }
    return null;
  }

  @override
  Future<double?> outputVolume() async => null;

  @override
  Future<void> configureAudio(AudioConfig config) async {}

  /// Looks a voice up by URI without converting the browser's voice list on
  /// every utterance.
  web.SpeechSynthesisVoice? _findVoice(String uri) {
    var cache = _voiceByUri;
    if (cache == null || !cache.containsKey(uri)) {
      cache = _voiceByUri = {
        for (final voice in _synth.getVoices().toDart) voice.voiceURI: voice,
      };
    }
    return cache[uri];
  }
}

/// One request being spoken, in one or more pieces.
class _Job {
  _Job(this.request, this.chunks);

  final SpeechRequest request;

  /// Consecutive `(start, end)` ranges of the text that together cover it.
  final List<(int, int)> chunks;

  /// The piece being spoken.
  int index = 0;
  bool started = false;
}
