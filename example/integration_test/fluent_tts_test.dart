// Runs against the real speech engine of a device, emulator, desktop or
// browser. Nothing here is mocked: these tests are how the native
// implementations get verified.
//
//   cd example
//   flutter test integration_test -d <device>
//
// The device needs at least one installed voice. Audio output is not
// required for the tests to pass, but listening to them is a good idea.

import 'package:fluent_tts/fluent_tts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _patience = Timeout(Duration(minutes: 2));
const _sample =
    'The quick brown fox jumps over the lazy dog. '
    'Pack my box with five dozen liquor jugs.';

/// Speaks [text] and returns how long the audio took, start to finish.
Future<Duration> _time(FluentTts tts, String text, double rate) async {
  final utterance = tts.speak(text, options: SpeechOptions(rate: rate));
  final watch = Stopwatch();
  final events = utterance.events.listen((event) {
    if (event is SpeechStarted) watch.start();
  });
  expect(await utterance.done, SpeechOutcome.completed);
  watch.stop();
  await events.cancel();
  return watch.elapsed;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final tts = FluentTts();

  tearDown(tts.stop);

  testWidgets('lists installed voices', (_) async {
    final voices = await tts.voices();
    expect(voices, isNotEmpty);
    expect(voices.every((v) => v.id.isNotEmpty), isTrue);
  }, timeout: _patience);

  testWidgets('reports start, then completion', (_) async {
    final utterance = tts.speak('Hello from fluent T T S.');
    final seen = <SpeechEvent>[];
    final events = utterance.events.listen(seen.add);

    expect(await utterance.done, SpeechOutcome.completed);
    await events.cancel();
    final lifecycle = seen.where((e) => e is! SpeechWord && e is! SpeechMuted);
    expect(lifecycle.first, isA<SpeechStarted>());
    expect(lifecycle.last, isA<SpeechCompleted>());
    expect(tts.isBusy, isFalse);
  }, timeout: _patience);

  testWidgets('word offsets point into the original text', (_) async {
    final utterance = tts.speak(_sample);
    final words = <SpeechWord>[];
    final events = utterance.words.listen(words.add);
    await utterance.done;
    await events.cancel();

    // Not every engine reports words (Linux, some browsers); when one does,
    // the offsets must be usable as they are.
    for (final word in words) {
      expect(_sample.substring(word.start, word.end), word.word);
      expect(word.word.trim(), isNotEmpty);
    }
  }, timeout: _patience);

  testWidgets('queued utterances are spoken in order', (_) async {
    final order = <String>[];
    final events = tts.events.listen((event) {
      if (event is SpeechCompleted) order.add(event.utteranceId);
    });
    final first = tts.speak('One.');
    final second = tts.speak('Two.', mode: QueueMode.add);
    final third = tts.speak('Three.', mode: QueueMode.add);

    expect(await third.done, SpeechOutcome.completed);
    await events.cancel();
    expect(order, [first.id, second.id, third.id]);
  }, timeout: _patience);

  testWidgets('stop cancels what is speaking and what is waiting', (_) async {
    final first = tts.speak('$_sample $_sample $_sample');
    final second = tts.speak('Never spoken.', mode: QueueMode.add);
    await first.events.firstWhere((e) => e is SpeechStarted);

    await tts.stop();
    expect(await first.done, SpeechOutcome.cancelled);
    expect(await second.done, SpeechOutcome.cancelled);
    expect(tts.isBusy, isFalse);

    // The engine must be usable straight away.
    expect(await tts.speak('Still here.').done, SpeechOutcome.completed);
  }, timeout: _patience);

  testWidgets('pause holds the utterance and resume finishes it', (_) async {
    final utterance = tts.speak('$_sample $_sample');
    await utterance.events.firstWhere((e) => e is SpeechStarted);

    if (!await tts.pause()) {
      // Chrome on Android cannot pause; nothing more to check there.
      await tts.stop();
      return;
    }
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(utterance.isFinished, isFalse, reason: 'kept speaking while paused');

    expect(await tts.resume(), isTrue);
    expect(await utterance.done, SpeechOutcome.completed);
  }, timeout: _patience);

  testWidgets('a rate of 2.0 is about twice as fast', (_) async {
    final normal = await _time(tts, _sample, 1.0);
    final fast = await _time(tts, _sample, 2.0);
    final ratio = normal.inMilliseconds / fast.inMilliseconds;

    // Engines add fixed pauses between sentences, so an exact 2.0 is not
    // expected; a platform whose speed scale is wrong lands far outside this.
    expect(ratio, inInclusiveRange(1.5, 2.6), reason: 'measured ${ratio}x');
  }, timeout: _patience);
}
