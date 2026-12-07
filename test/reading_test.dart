import 'dart:async';

import 'package:fluent_tts/fluent_tts.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_tts.dart';

void main() {
  late FakeTts fake;
  late FluentTts tts;

  setUp(() {
    fake = FakeTts();
    TtsPlatform.instance = fake;
    FluentTts.resetForTesting();
    tts = FluentTts();
  });

  tearDown(FluentTts.resetForTesting);

  String pid(Utterance utterance) => fake.requests
      .lastWhere((request) => request.id.startsWith('${utterance.id}#'))
      .id;

  group('reading controls', () {
    const text = 'One. Two. Three.'; // sentences start at 0, 5 and 10

    test(
      'startAt skips the beginning but keeps offsets on the whole text',
      () async {
        final utterance = tts.speak('Hello world', startAt: 6);
        final words = <SpeechWord>[];
        utterance.words.listen(words.add);
        expect(fake.requests.single.text, 'world');

        fake.emit(PlatformEventType.word, pid(utterance), start: 0, end: 5);
        await pumpEventQueue();
        expect(words.single.start, 6);
        expect(words.single.end, 11);
        expect(words.single.word, 'world');
        expect(tts.position, 6);
      },
    );

    test('seek restarts from the offset as a new segment', () async {
      final utterance = tts.speak(text);
      final seen = <SpeechEvent>[];
      utterance.events.listen(seen.add);
      final firstSegment = pid(utterance);
      fake.emit(PlatformEventType.started, firstSegment);

      expect(tts.seek(5), isTrue);
      expect(fake.requests.last.text, 'Two. Three.');
      expect(pid(utterance), isNot(firstSegment));

      // The platform starting the new segment is not a second "started", and
      // late reports about the old segment are dropped.
      fake.emit(PlatformEventType.started, pid(utterance));
      fake.emit(PlatformEventType.completed, firstSegment);
      fake.emit(PlatformEventType.word, pid(utterance), start: 0, end: 3);
      await pumpEventQueue();

      expect(seen.whereType<SpeechStarted>(), hasLength(1));
      expect(utterance.isFinished, isFalse);
      final word = seen.whereType<SpeechWord>().single;
      expect((word.start, word.end, word.word), (5, 8, 'Two'));

      fake.emit(PlatformEventType.completed, pid(utterance));
      expect(await utterance.done, SpeechOutcome.completed);
    });

    test('next and previous sentence move between sentence starts', () {
      tts.speak(text);
      expect(tts.nextSentence(), isTrue);
      expect(fake.requests.last.text, 'Two. Three.');
      expect(tts.nextSentence(), isTrue);
      expect(fake.requests.last.text, 'Three.');
      expect(tts.nextSentence(), isFalse); // already in the last sentence

      // At the very start of a sentence, "previous" goes one sentence back.
      expect(tts.previousSentence(), isTrue);
      expect(fake.requests.last.text, 'Two. Three.');
    });

    test('previous sentence restarts the current one when well into it', () {
      const long = 'First sentence here. Second sentence is a long one.';
      final utterance = tts.speak(long);
      // "long" in the second sentence starts at offset 42.
      fake.emit(PlatformEventType.word, pid(utterance), start: 42, end: 46);
      expect(tts.position, 42);

      expect(tts.previousSentence(), isTrue);
      expect(fake.requests.last.text, 'Second sentence is a long one.');
    });

    test('changeOptions continues from the current word', () {
      final utterance = tts.speak('Hello brave new world');
      fake.emit(PlatformEventType.word, pid(utterance), start: 6, end: 11);

      expect(tts.changeOptions(const SpeechOptions(rate: 2)), isTrue);
      expect(fake.requests.last.text, 'brave new world');
      expect(fake.requests.last.options.rate, 2);
      expect(utterance.options.rate, 2);
    });

    test('changeRate changes only the speed, from the current word', () {
      const voice = Voice(id: 'v', name: 'V', locale: 'en-US');
      final utterance = tts.speak(
        'Hello brave new world',
        options: const SpeechOptions(voice: voice, volume: 0.5),
      );
      fake.emit(PlatformEventType.word, pid(utterance), start: 6, end: 11);

      expect(tts.changeRate(1.5), isTrue);
      expect(fake.requests.last.text, 'brave new world');
      expect(fake.requests.last.options.rate, 1.5);
      expect(fake.requests.last.options.voice, voice);
      expect(fake.requests.last.options.volume, 0.5);
      expect(utterance.options.rate, 1.5);

      expect(tts.changeVolume(0.8), isTrue);
      expect(tts.changePitch(1.2), isTrue);
      expect(fake.requests.last.options.rate, 1.5);
      expect(fake.requests.last.options.volume, 0.8);
      expect(fake.requests.last.options.pitch, 1.2);
    });

    test('changeRate also applies to what is waiting in the queue', () async {
      final first = tts.speak('One.');
      final second = tts.speak('Two.', mode: QueueMode.add);

      expect(tts.changeRate(2), isTrue);
      expect(second.options.rate, 2);

      fake.emit(PlatformEventType.completed, pid(first));
      await pumpEventQueue();
      expect(fake.requests.last.text, 'Two.');
      expect(fake.requests.last.options.rate, 2);
    });

    test('a change while paused takes effect on resume', () async {
      final utterance = tts.speak('Hello brave new world');
      fake.emit(PlatformEventType.started, pid(utterance));
      fake.emit(PlatformEventType.word, pid(utterance), start: 6, end: 11);
      fake.emit(PlatformEventType.paused, pid(utterance));

      expect(tts.changeRate(2), isTrue);
      expect(tts.isPaused, isTrue);
      expect(fake.requests, hasLength(1)); // nothing is spoken meanwhile

      expect(await tts.resume(), isTrue);
      expect(tts.isPaused, isFalse);
      expect(fake.log, isNot(contains('resume'))); // sent again instead
      expect(fake.requests.last.text, 'brave new world');
      expect(fake.requests.last.options.rate, 2);
    });

    test('reading controls need something to be speaking', () {
      expect(tts.seek(3), isFalse);
      expect(tts.nextSentence(), isFalse);
      expect(tts.previousSentence(), isFalse);
      expect(tts.changeOptions(const SpeechOptions(rate: 2)), isFalse);
      expect(tts.changeRate(2), isFalse);
      expect(tts.position, isNull);
    });

    test('a change while paused applies when the system resumes too', () async {
      final utterance = tts.speak('Hello brave new world');
      final seen = <SpeechEvent>[];
      utterance.events.listen(seen.add);
      fake.emit(PlatformEventType.started, pid(utterance));
      fake.emit(PlatformEventType.word, pid(utterance), start: 6, end: 11);
      fake.emit(PlatformEventType.paused, pid(utterance));
      expect(tts.changeRate(2), isTrue);

      // Play is pressed on a headset or in the notification: the platform
      // resumes by itself, without resume() being called.
      fake.emit(PlatformEventType.resumed, pid(utterance));
      expect(tts.isPaused, isFalse);
      expect(fake.log, isNot(contains('resume')));
      expect(fake.requests, hasLength(2));
      expect(fake.requests.last.text, 'brave new world');
      expect(fake.requests.last.options.rate, 2);

      await pumpEventQueue();
      expect(seen.whereType<SpeechResumed>(), hasLength(1));
    });

    test('the system resuming without a change sends nothing again', () {
      final utterance = tts.speak('Hello brave new world');
      fake.emit(PlatformEventType.started, pid(utterance));
      fake.emit(PlatformEventType.paused, pid(utterance));
      fake.emit(PlatformEventType.resumed, pid(utterance));
      expect(tts.isPaused, isFalse);
      expect(fake.requests, hasLength(1));
    });

    test('pause before the engine has started holds the utterance', () async {
      final utterance = tts.speak(text);
      final seen = <SpeechEvent>[];
      utterance.events.listen(seen.add);
      final firstSegment = pid(utterance);

      // Nothing has started yet, so the engine is not asked to pause.
      expect(await tts.pause(), isTrue);
      expect(tts.isPaused, isTrue);
      expect(fake.log, isNot(contains('pause')));
      expect(fake.log.last, 'stop');

      // The engine starting what it was sent earlier changes nothing.
      fake.emit(PlatformEventType.started, firstSegment);
      fake.emit(PlatformEventType.completed, firstSegment);
      await pumpEventQueue();
      expect(utterance.isFinished, isFalse);
      expect(seen.map((event) => event.runtimeType), [SpeechPaused]);

      // Resuming speaks it from the beginning.
      expect(await tts.resume(), isTrue);
      expect(tts.isPaused, isFalse);
      expect(fake.requests, hasLength(2));
      expect(fake.requests.last.text, text);
      expect(pid(utterance), isNot(firstSegment));

      fake.emit(PlatformEventType.started, pid(utterance));
      fake.emit(PlatformEventType.completed, pid(utterance));
      expect(await utterance.done, SpeechOutcome.completed);
      await pumpEventQueue();
      expect(seen.map((event) => event.runtimeType), [
        SpeechPaused,
        SpeechResumed,
        SpeechStarted,
        SpeechCompleted,
      ]);
    });

    test('stop while held cancels and the next speak is normal', () async {
      final held = tts.speak(text);
      expect(await tts.pause(), isTrue);
      await tts.stop();
      expect(await held.done, SpeechOutcome.cancelled);
      expect(tts.isPaused, isFalse);

      final next = tts.speak('Again.');
      expect(fake.requests.last.text, 'Again.');
      fake.emit(PlatformEventType.started, pid(next));
      fake.emit(PlatformEventType.completed, pid(next));
      expect(await next.done, SpeechOutcome.completed);
    });

    test('pause after the engine has started is left to the engine', () async {
      final utterance = tts.speak(text);
      fake.emit(PlatformEventType.started, pid(utterance));
      expect(await tts.pause(), isTrue);
      expect(fake.log.last, 'pause');
      expect(fake.requests, hasLength(1));
    });

    test('seeking a paused utterance continues it', () async {
      final utterance = tts.speak(text);
      fake.emit(PlatformEventType.paused, pid(utterance));
      expect(tts.isPaused, isTrue);

      tts.seek(10);
      expect(tts.isPaused, isFalse);
      expect(fake.requests.last.text, 'Three.');
    });
  });

  group('saving to a file', () {
    test('a bare file name goes into the app\'s files folder', () async {
      final render = tts.synthesizeToFile('Hello', 'clip.wav');
      await pumpEventQueue();
      expect(fake.paths.single, '/files/clip.wav');
      expect(render.filePath, '/files/clip.wav');
    });

    test('a full path is used as it is', () {
      tts.synthesizeToFile('Hello', '/tmp/clip.wav');
      expect(fake.paths.single, '/tmp/clip.wav');
    });

    test('without a default folder, a bare name fails clearly', () async {
      fake.outputDirectory = null;
      final render = tts.synthesizeToFile('Hello', 'clip.wav');
      await expectLater(
        render.done,
        throwsA(
          isA<TtsException>().having((e) => e.code, 'code', 'unsupported'),
        ),
      );
    });
  });

  group('silence', () {
    test('takes its turn between two utterances', () async {
      final first = tts.speak('one');
      final pause = tts.silence(const Duration(milliseconds: 30));
      final second = tts.speak('two', mode: QueueMode.add);

      fake.emit(PlatformEventType.completed, pid(first));
      expect(fake.requests, hasLength(1)); // "two" waits for the pause

      expect(await pause.done, SpeechOutcome.completed);
      expect(fake.requests.last.text, 'two');
      expect(second.isFinished, isFalse);
    });

    test('can be paused, resumed and cancelled', () async {
      final pause = tts.silence(const Duration(milliseconds: 40));
      expect(await tts.pause(), isTrue);
      expect(tts.isPaused, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(pause.isFinished, isFalse); // the clock stood still

      expect(await tts.resume(), isTrue);
      expect(await pause.done, SpeechOutcome.completed);

      final another = tts.silence(const Duration(seconds: 30));
      await tts.stop();
      expect(await another.done, SpeechOutcome.cancelled);
    });
  });

  group('voice for a language', () {
    const croatian = Voice(id: 'lana', name: 'Lana', locale: 'hr-HR');
    const bosnian = Voice(id: 'bs1', name: 'Goran', locale: 'bs-BA');
    const montenegrin = Voice(id: 'me1', name: 'Milica', locale: 'cnr-ME');
    const serbian = Voice(id: 'sr1', name: 'Milena', locale: 'sr-RS');
    const english = Voice(id: 'en1', name: 'Samantha', locale: 'en-US');
    const inSerbian = SpeechOptions(language: 'sr-RS');

    // Tests run as Android unless told otherwise.
    void runAs(TargetPlatform platform) =>
        debugDefaultTargetPlatformOverride = platform;
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    Future<VoiceUnavailableException> failure(Utterance utterance) async {
      try {
        await utterance.done;
      } on VoiceUnavailableException catch (e) {
        return e;
      }
      fail('expected the utterance to fail for lack of a voice');
    }

    test('changing the app language stops speech in the old one', () async {
      fake.installed = const [serbian, english];
      tts.language = 'sr';
      final spoken = tts.speak('Dobar dan');
      final queued = tts.speak('Laku noc', mode: QueueMode.add);
      await pumpEventQueue();
      expect(fake.requests, hasLength(1));

      // Another script or region of the same language changes nothing.
      tts.language = 'sr-Latn-RS';
      expect(spoken.isFinished, isFalse);
      expect(fake.log, isNot(contains('stop')));

      tts.language = 'en';
      expect(await spoken.done, SpeechOutcome.cancelled);
      expect(await queued.done, SpeechOutcome.cancelled);
      expect(fake.log.last, 'stop');
      expect(tts.isBusy, isFalse);

      // Speech after the change is in the new language.
      tts.speak('Good day');
      await pumpEventQueue();
      expect(fake.requests.last.text, 'Good day');
      expect(fake.requests.last.options.language, 'en');
    });

    test('only speech in the old language is cancelled', () async {
      fake.installed = const [serbian, english, croatian];
      tts.language = 'sr';
      const inEnglish = SpeechOptions(language: 'en');
      final lesson = tts.speak('Good day', options: inEnglish);
      final queuedSerbian = tts.speak('Dobar dan', mode: QueueMode.add);
      final queuedEnglish = tts.speak(
        'Good night',
        options: inEnglish,
        mode: QueueMode.add,
      );
      await pumpEventQueue();

      tts.language = 'hr';
      expect(await queuedSerbian.done, SpeechOutcome.cancelled);
      expect(lesson.isFinished, isFalse);
      expect(queuedEnglish.isFinished, isFalse);
      expect(fake.log, isNot(contains('stop'))); // the English plays on
      expect(tts.pendingCount, 2);

      fake.emit(PlatformEventType.completed, pid(lesson));
      await pumpEventQueue();
      expect(fake.requests.last.text, 'Good night');
    });

    test('cancelling the active utterance starts the next one', () async {
      fake.installed = const [serbian, english, croatian];
      tts.language = 'sr';
      final spoken = tts.speak('Dobar dan');
      final queuedEnglish = tts.speak(
        'Good night',
        options: const SpeechOptions(language: 'en'),
        mode: QueueMode.add,
      );
      await pumpEventQueue();

      tts.language = 'hr';
      expect(await spoken.done, SpeechOutcome.cancelled);
      expect(fake.log, contains('stop'));
      await pumpEventQueue();
      expect(fake.requests.last.text, 'Good night');
      expect(queuedEnglish.isFinished, isFalse);
    });

    test('speech in another language survives the change', () async {
      fake.installed = const [serbian, english, croatian];
      tts.language = 'sr';
      final lesson = tts.speak(
        'Good day',
        options: const SpeechOptions(language: 'en'),
      );
      await pumpEventQueue();

      tts.language = 'hr';
      expect(lesson.isFinished, isFalse);
      expect(fake.log, isNot(contains('stop')));
    });

    test(
      'an installed voice for the language is left to the platform',
      () async {
        fake.installed = const [english, serbian, croatian];
        final utterance = tts.speak('Добар дан', options: inSerbian);
        await pumpEventQueue();

        expect(fake.requests.single.text, 'Добар дан');
        expect(fake.requests.single.options.voice, isNull);
        expect(utterance.substituteVoice, isNull);
        expect(utterance.transliterated, isFalse);
      },
    );

    test('a related voice reads it, with the script converted', () async {
      fake.installed = const [english, croatian];
      final utterance = tts.speak('Љубав њива', options: inSerbian);
      final words = <SpeechWord>[];
      utterance.words.listen(words.add);
      await pumpEventQueue();

      expect(fake.requests.single.text, 'Ljubav njiva');
      expect(fake.requests.single.options.voice, croatian);
      expect(utterance.substituteVoice, croatian);
      expect(utterance.transliterated, isTrue);
      expect(fake.log, isNot(contains('openVoiceSettings')));

      // "njiva" is at 7..12 in the converted text and 6..10 in the original.
      fake.emit(PlatformEventType.word, pid(utterance), start: 7, end: 12);
      await pumpEventQueue();
      expect((words.single.start, words.single.end), (6, 10));
      expect(words.single.word, 'њива');
    });

    test('for Serbian, Montenegrin and Bosnian come before Croatian', () async {
      fake.installed = const [croatian, bosnian, montenegrin];
      final first = tts.speak('Dobar dan', options: inSerbian);
      await pumpEventQueue();
      expect(first.substituteVoice, montenegrin);
      expect(first.transliterated, isFalse); // nothing to convert

      FluentTts.resetForTesting();
      fake = FakeTts()..installed = const [croatian, bosnian];
      TtsPlatform.instance = fake;
      final second = FluentTts().speak('Добар дан', options: inSerbian);
      await pumpEventQueue();
      expect(second.substituteVoice, bosnian);
      expect(fake.requests.single.text, 'Dobar dan');
    });

    test('an installed related voice reads it on every platform', () async {
      for (final platform in TargetPlatform.values) {
        runAs(platform);
        FluentTts.resetForTesting();
        fake = FakeTts()..installed = const [english, bosnian];
        TtsPlatform.instance = fake;

        // The app is in Serbian; only Bosnian is installed: Bosnian reads.
        final utterance = FluentTts().speak('Добар дан', options: inSerbian);
        await pumpEventQueue();
        expect(utterance.substituteVoice, bosnian, reason: '$platform');
        expect(utterance.transliterated, isTrue);
        expect(fake.requests.single.text, 'Dobar dan');
        expect(fake.requests.single.options.voice, bosnian);
        expect(utterance.isFinished, isFalse);
      }
    });

    test('it works in every direction within the family', () async {
      const inCroatian = SpeechOptions(language: 'hr-HR');
      const inBosnian = SpeechOptions(language: 'bs-BA');
      const inMontenegrin = SpeechOptions(language: 'cnr-ME');

      fake.installed = const [english, serbian];
      for (final options in [inCroatian, inBosnian, inMontenegrin]) {
        final utterance = tts.speak('Dobar dan', options: options);
        await pumpEventQueue();
        expect(utterance.substituteVoice, serbian, reason: options.language);
        // A Serbian voice reads both scripts; nothing is converted.
        expect(utterance.transliterated, isFalse);
      }
    });

    test('VoiceFallback.askFirst waits for the user to agree', () async {
      const asking = SpeechOptions(
        language: 'sr-RS',
        voiceFallback: VoiceFallback.askFirst,
      );
      fake.installed = const [english, croatian];

      final error = await failure(tts.speak('Добар дан', options: asking));
      expect(error.code, 'voice_unavailable');
      expect(error.language, 'sr-RS');
      expect(error.relatedVoices, [croatian]);
      expect(error.settingsOpened, isFalse);
      // Everything needed to speak it again once the user has decided.
      expect(error.text, 'Добар дан');
      expect(error.options, asking);
      expect(fake.requests, isEmpty);

      tts.allowRelatedVoice('sr-RS'); // what the dialog's button does
      final utterance = tts.speak('Добар дан', options: asking);
      await pumpEventQueue();
      expect(utterance.substituteVoice, croatian);
      expect(fake.requests.single.text, 'Dobar dan');
    });

    test('nothing is opened unless the user asks', () async {
      fake.installed = const [english];
      final error = await failure(
        tts.speak('Bonjour', options: const SpeechOptions(language: 'fr-FR')),
      );
      expect(error.relatedVoices, isEmpty);
      expect(error.settingsOpened, isFalse);
      expect(fake.log, isNot(contains('openVoiceSettings')));
      expect(fake.requests, isEmpty);
      expect(tts.isBusy, isFalse);

      // The button in the dialog calls this.
      expect(await tts.openVoiceSettings(), isTrue);
      expect(fake.log, contains('openVoiceSettings'));
    });

    test(
      'opening the settings automatically is opt-in, and happens once',
      () async {
        fake.installed = const [english];
        tts.openSettingsWhenVoiceMissing = true;
        const inFrench = SpeechOptions(language: 'fr-FR');

        final error = await failure(tts.speak('Bonjour', options: inFrench));
        expect(error.settingsOpened, isTrue);

        // A second utterance in the same language does not open them again.
        final again = await failure(tts.speak('Salut', options: inFrench));
        expect(again.settingsOpened, isFalse);
        expect(fake.log.where((c) => c == 'openVoiceSettings'), hasLength(1));

        // After the voice list was re-read, the offer is made afresh.
        await tts.voices(refresh: true);
        await failure(tts.speak('Bonjour', options: inFrench));
        expect(fake.log.where((c) => c == 'openVoiceSettings'), hasLength(2));
      },
    );

    test('a voice that still has to be downloaded cannot speak', () async {
      const notDownloaded = Voice(
        id: 'sr-x',
        name: 'Serbian',
        locale: 'sr-RS',
        installed: false,
      );
      fake.installed = const [english, notDownloaded];

      expect(await tts.voices(language: 'sr'), isEmpty);
      expect(await tts.voices(language: 'sr', includeNotInstalled: true), [
        notDownloaded,
      ]);
      expect(await tts.languageStatus('sr-RS'), LanguageStatus.downloadable);
      expect(await tts.languageStatus('en'), LanguageStatus.installed);
      expect(await tts.languageStatus('fr'), LanguageStatus.unavailable);
      expect(await tts.isLanguageAvailable('sr'), isFalse);

      final error = await failure(tts.speak('Dobar dan', options: inSerbian));
      expect(error.downloadable, isTrue);
      expect(fake.requests, isEmpty);
    });

    test('VoiceFallback.none never uses a related voice', () async {
      fake.installed = const [croatian];
      tts.allowRelatedVoice('sr');
      final error = await failure(
        tts.speak(
          'Dobar dan',
          options: inSerbian.copyWith(voiceFallback: VoiceFallback.none),
        ),
      );
      expect(error.relatedVoices, isEmpty); // nothing to offer either
      expect(fake.requests, isEmpty);
    });

    test('defaultVoice prefers what the system says', () async {
      const second = Voice(id: 'en2', name: 'Zoe', locale: 'en-US');
      fake.installed = const [english, second, croatian];
      expect(await tts.defaultVoice(language: 'en'), english); // best installed

      fake.systemDefaultVoice = 'en2';
      expect(await tts.defaultVoice(language: 'en'), second);
      expect(await tts.defaultVoice(language: 'fr'), isNull);
    });

    test('a voice lookup overtaken by new options is discarded', () async {
      fake.installed = const [croatian, english];
      fake.voicesGate = Completer<void>();

      // Serbian has no voice here, so the lookup would settle on Croatian.
      // Before it answers, the utterance is held and switched to English.
      final utterance = tts.speak('Good day', options: inSerbian);
      expect(await tts.pause(), isTrue);
      expect(tts.changeOptions(const SpeechOptions(language: 'en-US')), isTrue);

      // The answer for Serbian arrives now, too late to count.
      fake.voicesGate!.complete();
      await pumpEventQueue();
      expect(fake.requests, isEmpty);
      expect(utterance.substituteVoice, isNull);

      // Resuming looks the voice up again, for English this time.
      expect(await tts.resume(), isTrue);
      await pumpEventQueue();
      expect(fake.requests.single.text, 'Good day');
      expect(fake.requests.single.options.language, 'en-US');
      expect(fake.requests.single.options.voice, isNull);
      expect(utterance.substituteVoice, isNull);
      expect(utterance.transliterated, isFalse);
    });

    test('defaultVoice is the voice of the app language', () async {
      fake.installed = const [english, croatian];
      fake.systemDefaultVoice = english.id; // what the device is set to

      // Without an app language the system's choice is all there is.
      expect(await tts.defaultVoice(), english);

      tts.language = 'hr-HR';
      expect(await tts.defaultVoice(), croatian);

      // A script or region no voice is listed under still finds the language.
      tts.language = 'hr-Latn-BA';
      expect(await tts.defaultVoice(), croatian);

      // Serbian has no voice here. Croatian would read it, so that is it.
      tts.language = 'sr';
      expect(await tts.defaultVoice(), croatian);

      tts.language = 'fr';
      expect(await tts.defaultVoice(), isNull);
      expect(await tts.defaultVoice(language: 'en'), english);
    });

    test('VoiceFallback.platformDefault sends it without looking', () {
      fake.installed = const [english];
      tts.speak(
        'Dobar dan',
        options: inSerbian.copyWith(
          voiceFallback: VoiceFallback.platformDefault,
        ),
      );
      expect(fake.requests.single.text, 'Dobar dan');
      expect(fake.log, isNot(contains('voices')));
    });

    test(
      'an empty voice list is not trusted: the platform gets to try',
      () async {
        tts.speak('Dobar dan', options: inSerbian);
        await pumpEventQueue();
        expect(fake.requests.single.text, 'Dobar dan');
      },
    );

    test('isLanguageAvailable ignores the region', () async {
      fake.installed = const [croatian];
      expect(await tts.isLanguageAvailable('hr'), isTrue);
      expect(await tts.isLanguageAvailable('hr-BA'), isTrue);
      expect(await tts.isLanguageAvailable('sr-RS'), isFalse);
    });
  });
}
