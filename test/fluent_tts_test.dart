import 'package:fluent_tts/fluent_tts.dart';
import 'package:fluent_tts/src/method_channel_tts.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_tts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('FluentTts', () {
    late FakeTts fake;
    late FluentTts tts;

    setUp(() {
      fake = FakeTts();
      TtsPlatform.instance = fake;
      FluentTts.resetForTesting();
      tts = FluentTts();
    });

    tearDown(FluentTts.resetForTesting);

    /// The id the platform was given for the live segment of [utterance].
    String pid(Utterance utterance) => fake.requests
        .lastWhere((request) => request.id.startsWith('${utterance.id}#'))
        .id;

    test('there is exactly one instance', () {
      expect(identical(FluentTts(), tts), isTrue);
      expect(identical(FluentTts.instance, tts), isTrue);
    });

    test(
      'speak reports events and completes when the platform is done',
      () async {
        final utterance = tts.speak('Hello world');
        final seen = <SpeechEvent>[];
        utterance.events.listen(seen.add);

        expect(fake.requests.single.text, 'Hello world');
        expect(fake.requests.single.id, startsWith(utterance.id));
        expect(tts.isBusy, isTrue);

        fake.emit(PlatformEventType.started, pid(utterance));
        fake.emit(PlatformEventType.word, pid(utterance), start: 6, end: 11);
        fake.emit(PlatformEventType.completed, pid(utterance));

        expect(await utterance.done, SpeechOutcome.completed);
        await pumpEventQueue();
        expect(seen[0], isA<SpeechStarted>());
        expect((seen[1] as SpeechWord).word, 'world');
        expect(seen[2], isA<SpeechCompleted>());
        expect(tts.isBusy, isFalse);
      },
    );

    test('the platform gets one utterance at a time, in order', () async {
      final first = tts.speak('one');
      final second = tts.speak('two', mode: QueueMode.add);
      final third = tts.speak('three', mode: QueueMode.add);
      expect(first.id, isNot(second.id));
      expect(fake.requests.map((r) => r.text), ['one']);
      expect(tts.pendingCount, 3);

      fake.emit(PlatformEventType.completed, pid(first));
      expect(fake.requests.map((r) => r.text), ['one', 'two']);

      fake.emit(PlatformEventType.completed, pid(second));
      fake.emit(PlatformEventType.completed, pid(third));
      expect(await third.done, SpeechOutcome.completed);
      expect(tts.pendingCount, 0);
    });

    test(
      'events has delivered the last event by the time done completes',
      () async {
        final ended = <String>[];
        tts.events.listen((event) {
          if (event is SpeechCompleted || event is SpeechFailed) {
            ended.add(event.utteranceId);
          }
        });
        final completed = tts.speak('one');
        final failed = tts.speak('two', mode: QueueMode.add);

        fake.emit(PlatformEventType.completed, pid(completed));
        expect(await completed.done, SpeechOutcome.completed);
        expect(ended, [completed.id]);

        fake.emit(PlatformEventType.failed, pid(failed));
        await expectLater(failed.done, throwsA(isA<TtsException>()));
        expect(ended, [completed.id, failed.id]);
      },
    );

    test('flush cancels the active and waiting utterances', () async {
      final first = tts.speak('one');
      final second = tts.speak('two', mode: QueueMode.add);
      final firstPid = pid(first);

      final third = tts.speak('three');
      expect(await first.done, SpeechOutcome.cancelled);
      expect(await second.done, SpeechOutcome.cancelled);
      expect(
        fake.log,
        containsAllInOrder(['speak:one', 'stop', 'speak:three']),
      );
      expect(fake.log, isNot(contains('speak:two')));

      // A late platform report about a dropped utterance changes nothing.
      fake.emit(PlatformEventType.completed, firstPid);
      expect(third.isFinished, isFalse);
    });

    test('stop cancels everything and silences the platform', () async {
      final first = tts.speak('one');
      final second = tts.speak('two', mode: QueueMode.add);
      await tts.stop();
      expect(await first.done, SpeechOutcome.cancelled);
      expect(await second.done, SpeechOutcome.cancelled);
      expect(fake.log.last, 'stop');
      expect(tts.isBusy, isFalse);
    });

    test('a failure ends that utterance and the queue moves on', () async {
      final first = tts.speak('one');
      final second = tts.speak('two', mode: QueueMode.add);
      fake.emit(PlatformEventType.failed, pid(first), message: 'boom');

      await expectLater(
        first.done,
        throwsA(
          isA<TtsException>().having((e) => e.message, 'message', 'boom'),
        ),
      );
      expect(fake.requests.last.text, 'two');
      expect(second.isFinished, isFalse);
    });

    test('a platform that refuses to speak fails the utterance', () async {
      fake.speakError = const TtsException('engine_unavailable', 'no engine');
      final utterance = tts.speak('Hello');
      await expectLater(
        utterance.done,
        throwsA(
          isA<TtsException>().having(
            (e) => e.code,
            'code',
            'engine_unavailable',
          ),
        ),
      );
      expect(tts.isBusy, isFalse);
    });

    test(
      'empty text completes in its turn without reaching the platform',
      () async {
        final first = tts.speak('one');
        final blank = tts.speak('   ', mode: QueueMode.add);
        await pumpEventQueue();
        expect(blank.isFinished, isFalse);

        fake.emit(PlatformEventType.completed, pid(first));
        expect(await blank.done, SpeechOutcome.completed);
        expect(fake.requests, hasLength(1));
      },
    );

    test('speak without options uses the defaults', () {
      tts.defaults = const SpeechOptions(rate: 1.5, volume: 0.4);
      tts.speak('Hello');
      expect(fake.requests.last.options.rate, 1.5);
      expect(fake.requests.last.options.volume, 0.4);

      // Options given to an utterance are used as they are.
      tts.speak('Hello', options: const SpeechOptions(rate: 2));
      expect(fake.requests.last.options.rate, 2);
      expect(fake.requests.last.options.volume, 1);
    });

    test('speed is normal by default, and changeRate is remembered', () {
      expect(tts.defaults.rate, 1.0);

      expect(tts.changeRate(1.3), isFalse); // nothing is speaking yet
      expect(tts.defaults.rate, 1.3);
      tts.speak('Hello');
      expect(fake.requests.last.options.rate, 1.3);
    });

    test('pause state follows what the platform reports', () async {
      expect(await tts.pause(), isFalse); // nothing to pause

      final utterance = tts.speak('Hello');
      fake.emit(PlatformEventType.started, pid(utterance));
      expect(await tts.pause(), isTrue);
      fake.emit(PlatformEventType.paused, pid(utterance));
      expect(tts.isPaused, isTrue);
      expect(await tts.pause(), isFalse); // already paused

      expect(await tts.resume(), isTrue);
      fake.emit(PlatformEventType.resumed, pid(utterance));
      expect(tts.isPaused, isFalse);
    });

    test('zero volume is reported as SpeechMuted', () async {
      final utterance = tts.speak('Hello');
      final seen = <SpeechEvent>[];
      utterance.events.listen(seen.add);
      fake.emit(PlatformEventType.muted, pid(utterance));
      fake.emit(PlatformEventType.completed, pid(utterance));
      await utterance.done;
      await pumpEventQueue();
      expect(seen.first, isA<SpeechMuted>());
    });

    test('file rendering waits its turn and carries the path', () async {
      final spoken = tts.speak('one');
      final file = tts.synthesizeToFile('two', '/tmp/two.wav');
      expect(fake.log, isNot(contains('file:two')));

      fake.emit(PlatformEventType.completed, pid(spoken));
      expect(fake.log, contains('file:two'));
      expect(fake.paths.single, '/tmp/two.wav');
      expect(spoken.isFinished, isTrue);
      expect(file.filePath, '/tmp/two.wav');
    });

    test(
      'voices are sorted, filtered and read from the platform once',
      () async {
        fake.installed = const [
          Voice(id: 'a', name: 'Alice', locale: 'en-US'),
          Voice(id: 'c', name: 'Chloé', locale: 'fr-FR'),
          Voice(
            id: 'b',
            name: 'Bea',
            locale: 'en-US',
            quality: VoiceQuality.premium,
          ),
        ];
        expect((await tts.voices(language: 'en')).map((v) => v.id), ['b', 'a']);
        expect(await tts.languages(), ['en-US', 'fr-FR']);
        expect(fake.log.where((c) => c == 'voices'), hasLength(1));

        await tts.voices(refresh: true);
        expect(fake.log.where((c) => c == 'voices'), hasLength(2));
      },
    );

    test('the platform learns the audio defaults on first use', () {
      expect(fake.config, isNull);
      tts.speak('Hello');
      expect(fake.config, const AudioConfig());
      expect(fake.config!.otherAudio, OtherAudio.duck);
    });

    test(
      'an explicit iOS audio session is passed on, and can be undone',
      () async {
        await tts.configureAudio(
          navigationGuidance: true,
          iosSession: const IosAudioSession(
            category: IosAudioCategory.playAndRecord,
            options: {
              IosAudioOption.allowBluetooth,
              IosAudioOption.defaultToSpeaker,
            },
            mode: IosAudioMode.voiceChat,
          ),
        );
        final sent = fake.config!.toMap();
        expect(sent['navigationGuidance'], isTrue);
        expect(sent['iosSession'], {
          'category': 'playAndRecord',
          'options': ['allowBluetooth', 'defaultToSpeaker'],
          'mode': 'voiceChat',
        });

        await tts.configureAudio(iosSession: IosAudioSession.automatic);
        expect(fake.config!.toMap()['iosSession'], isNull);
        expect(tts.audioConfig.navigationGuidance, isTrue); // untouched
      },
    );

    test('a refused setting is not kept', () async {
      await tts.configureAudio(otherAudio: OtherAudio.mix);
      fake.configureError = const TtsException(
        'background_not_set_up',
        'add this to the manifest',
      );
      await expectLater(
        tts.configureAudio(backgroundPlayback: true),
        throwsA(
          isA<TtsException>().having(
            (e) => e.code,
            'code',
            'background_not_set_up',
          ),
        ),
      );
      expect(tts.audioConfig.backgroundPlayback, isFalse);
      expect(tts.audioConfig.otherAudio, OtherAudio.mix); // the rest stands

      fake.configureError = null;
      await tts.configureAudio(backgroundPlayback: true);
      expect(fake.config!.toMap()['backgroundPlayback'], isTrue);
    });

    test('configureAudio only changes what is passed', () async {
      await tts.configureAudio(otherAudio: OtherAudio.mix);
      await tts.configureAudio(respectSilentMode: true);
      expect(
        fake.config,
        const AudioConfig(respectSilentMode: true, otherAudio: OtherAudio.mix),
      );
      expect(tts.audioConfig, fake.config);

      tts.speak('Hello'); // must not reset it to the defaults
      expect(fake.log.where((c) => c == 'configureAudio'), hasLength(2));
    });
  });

  group('MethodChannelTts', () {
    const methods = MethodChannel('fluent_tts/methods');
    const events = EventChannel('fluent_tts/events');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    late List<MethodCall> calls;
    MockStreamHandlerEventSink? native;

    setUp(() {
      calls = <MethodCall>[];
      native = null;
      messenger.setMockMethodCallHandler(methods, (call) async {
        calls.add(call);
        if (call.method == 'getVoices') {
          return [
            {'id': 'b', 'name': 'Bea', 'locale': 'en_US', 'quality': 'premium'},
            {'name': 'no id'},
          ];
        }
        if (call.method == 'stop') {
          throw PlatformException(code: 'engine_unavailable', message: 'gone');
        }
        return null;
      });
      messenger.setMockStreamHandler(
        events,
        MockStreamHandler.inline(onListen: (_, sink) => native = sink),
      );
    });

    tearDown(() {
      messenger.setMockMethodCallHandler(methods, null);
      messenger.setMockStreamHandler(events, null);
    });

    test('encodes requests and decodes events', () async {
      final platform = MethodChannelTts();
      final received = <PlatformEvent>[];
      final subscription = platform.events.listen(received.add);

      await platform.speak(
        const SpeechRequest(
          id: 'a',
          text: 'Hi',
          options: SpeechOptions(language: 'fr-FR', rate: 9, pitch: 1.5),
        ),
      );
      final args = calls.single.arguments as Map;
      expect(calls.single.method, 'speak');
      expect(args['id'], 'a');
      expect(args['text'], 'Hi');
      expect(args['language'], 'fr-FR');
      expect(args['rate'], 3.0); // clamped
      expect(args['pitch'], 1.5);

      await pumpEventQueue();
      native!.success({'type': 'progress', 'id': 'a', 'start': 0, 'end': 2});
      native!.success({'type': 'not-a-type', 'id': 'a'});
      native!.success({'type': 'done', 'id': 'a'});
      await pumpEventQueue();
      expect(received.map((e) => e.type), [
        PlatformEventType.word,
        PlatformEventType.completed,
      ]);
      expect(received.first.end, 2);
      await subscription.cancel();
    });

    test('decodes voices and skips malformed ones', () async {
      final voices = await MethodChannelTts().voices();
      expect(voices.single.locale, 'en-US');
      expect(voices.single.quality, VoiceQuality.premium);
    });

    test('platform errors become TtsException', () async {
      await expectLater(
        MethodChannelTts().stop(),
        throwsA(
          isA<TtsException>().having(
            (e) => e.code,
            'code',
            'engine_unavailable',
          ),
        ),
      );
    });
  });
}
