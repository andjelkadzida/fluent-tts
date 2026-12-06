import 'package:fluent_tts/fluent_tts.dart';
import 'package:fluent_tts/flutter_tts_compat.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_tts.dart';

void main() {
  late FakeTts fake;
  late FlutterTts flutterTts;

  setUp(() {
    fake = FakeTts();
    TtsPlatform.instance = fake;
    FluentTts.resetForTesting();
    flutterTts = FlutterTts();
  });

  tearDown(() async {
    await flutterTts.dispose();
    FluentTts.resetForTesting();
  });

  test('settings made with the old API reach the utterance', () async {
    fake.installed = const [Voice(id: 'lana', name: 'Lana', locale: 'hr-HR')];
    await flutterTts.setLanguage('en-US');
    await flutterTts.setSpeechRate(0.5); // flutter_tts: normal speed on mobile
    await flutterTts.setPitch(1.2);
    await flutterTts.setVolume(0.4);
    expect(await flutterTts.speak('Hello'), 1);

    final options = fake.requests.single.options;
    expect(options.language, 'en-US');
    expect(options.rate, 1.0);
    expect(options.pitch, 1.2);
    expect(options.volume, 0.4);

    expect(await flutterTts.setVoice({'name': 'Lana', 'locale': 'hr-HR'}), 1);
    expect(await flutterTts.setVoice({'name': 'Nobody'}), 0);
    await flutterTts.speak('Bok');
    expect(fake.requests.last.options.voice?.id, 'lana');
  });

  test('voices and languages come back in the old shapes', () async {
    fake.installed = const [Voice(id: 'lana', name: 'Lana', locale: 'hr-HR')];
    expect(await flutterTts.getVoices, [
      {'name': 'Lana', 'locale': 'hr-HR'},
    ]);
    expect(await flutterTts.getLanguages, ['hr-HR']);
    expect(await flutterTts.isLanguageAvailable('hr-HR'), isTrue);
  });

  test('handlers fire for what this object spoke', () async {
    final calls = <String>[];
    flutterTts
      ..setStartHandler(() => calls.add('start'))
      ..setCompletionHandler(() => calls.add('complete'))
      ..setProgressHandler((text, start, end, word) => calls.add('word:$word'));

    await flutterTts.speak('Hello world');
    final id = fake.requests.single.id;
    fake.emit(PlatformEventType.started, id);
    fake.emit(PlatformEventType.word, id, start: 6, end: 11);
    fake.emit(PlatformEventType.completed, id);
    await pumpEventQueue();

    expect(calls, ['start', 'word:world', 'complete']);
  });

  test('awaitSpeakCompletion waits for the end of speech', () async {
    await flutterTts.awaitSpeakCompletion(true);
    var finished = false;
    final speaking = flutterTts.speak('Hello').then((_) => finished = true);
    await pumpEventQueue();
    expect(finished, isFalse);

    fake.emit(PlatformEventType.completed, fake.requests.single.id);
    await speaking;
    expect(finished, isTrue);
  });

  test('queue mode 1 adds instead of replacing', () async {
    await flutterTts.setQueueMode(1);
    await flutterTts.speak('one');
    await flutterTts.speak('two');
    expect(fake.requests.map((r) => r.text), ['one']);
    expect(FluentTts().pendingCount, 2);
  });
}
