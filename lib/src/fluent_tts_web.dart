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

  /// A deliberately slow estimate of speaking speed at rate 1.0, used to
  /// guess the position in browsers that do not report words: it errs
  /// towards repeating a few words after a pause rather than skipping some.
  static const double _slowCharsPerSecond = 10;

  /// How many characters to hand the browser at once.
  ///
  /// Desktop Chrome silently cuts an utterance off after roughly fifteen
  /// seconds with some voices. Pieces of about ten seconds stay clear of
  /// that at any speed.
  static int _chunkLimit(double rate) =>
      (160 * rate.clamp(0.1, 3.0)).round().clamp(80, 300).toInt();

  /// Speaks the current piece of [job] and chains to the next one. After a
  /// pause, [from] is where in that piece to continue.
  void _speakChunk(web.SpeechSynthesis synth, _Job job, {int? from}) {
    final request = job.request;
    final id = request.id;
    final text = request.text;
    final options = request.options;
    final (chunkStart, chunkEnd) = job.chunks[job.index];
    final pieceStart = from == null
        ? chunkStart
        : from.clamp(chunkStart, chunkEnd).toInt();

    job.pieceStart = pieceStart;
    job.word = null;
    job.clock
      ..stop()
      ..reset();
    final generation = ++job.generation;

    final utterance = web.SpeechSynthesisUtterance(
      text.substring(pieceStart, chunkEnd),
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

    // Events of a job that was stopped or replaced, and of an utterance
    // that was cut short by a pause, arrive late; drop them.
    bool live() => identical(_job, job) && job.generation == generation;

    void send(PlatformEventType type, {int? start, int? end, String? message}) {
      _events.add(
        PlatformEvent(type, id, start: start, end: end, message: message),
      );
    }

    utterance.onstart = ((web.Event _) {
      if (!live()) return;
      job.clock
        ..reset()
        ..start();
      if (job.started) return;
      job.started = true;
      send(PlatformEventType.started);
    }).toJS;
    // The browser's own pause and resume are not used (see [pause]), so
    // there is nothing to listen to for them.
    utterance.onend = ((web.Event _) {
      if (!live()) return;
      job.clock.stop();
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
      final start = pieceStart + event.charIndex;
      if (start < pieceStart || start >= chunkEnd) return;
      job.word = start;
      job.reportsWords = true;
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

  /// Pauses by stopping the browser and remembering the word it had
  /// reached; [resume] speaks on from there.
  ///
  /// The browser's own pause is not used because it cannot be relied on:
  /// Chrome on Android ends the utterance instead of pausing it, some
  /// browsers pause without ever saying so, and desktop Chrome can fail to
  /// resume after a long pause. Done this way, pausing behaves the same in
  /// every browser.
  @override
  Future<bool> pause() async {
    final job = _job;
    if (job == null || job.resumeAt != null) return false;
    final synth = _synth;
    job.clock.stop();
    job.resumeAt = _resumePoint(job);
    job.generation++; // what the cut-off utterance still reports is unwanted
    _live = null;
    synth.cancel();
    _events.add(PlatformEvent(PlatformEventType.paused, job.request.id));
    return true;
  }

  @override
  Future<bool> resume() async {
    final job = _job;
    final at = job?.resumeAt;
    if (job == null || at == null) return false;
    final synth = _synth;
    job.resumeAt = null;
    _events.add(PlatformEvent(PlatformEventType.resumed, job.request.id));
    _speakChunk(synth, job, from: at);
    return true;
  }

  /// Where in the text to continue [job] after a pause that happens now:
  /// the start of the word being spoken.
  int _resumePoint(_Job job) {
    final word = job.word;
    if (word != null) return word;
    // A browser that reports words has not reported one for this piece yet.
    if (job.reportsWords) return job.pieceStart;

    // This browser does not say where it is. Estimate it from the clock, on
    // the slow side, and go back to the start of that word.
    final text = job.request.text;
    final (_, chunkEnd) = job.chunks[job.index];
    final rate = job.request.options.rate.clamp(0.1, 3.0);
    final seconds = job.clock.elapsedMilliseconds / 1000;
    final spoken = (seconds * _slowCharsPerSecond * rate).floor();
    var at = job.pieceStart + spoken;
    if (at > chunkEnd - 1) at = chunkEnd - 1;
    while (at > job.pieceStart && text[at - 1].trim().isNotEmpty) {
      at--;
    }
    return at < job.pieceStart ? job.pieceStart : at;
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

  /// Where in the text the utterance now in the browser begins: the start of
  /// the piece, or later when it continues after a pause.
  int pieceStart = 0;

  /// Start of the last word the browser reported for that utterance.
  int? word;

  /// Whether this browser reports words at all.
  bool reportsWords = false;

  /// Runs while that utterance is audible, for browsers that report no words.
  final Stopwatch clock = Stopwatch();

  /// Where to continue from; set while paused.
  int? resumeAt;

  /// Counts the utterances handed to the browser for this job, so that
  /// events of one that was cut short can be told apart and ignored.
  int generation = 0;
}
