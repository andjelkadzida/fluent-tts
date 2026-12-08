import 'package:fluent_tts/fluent_tts.dart';
import 'package:fluent_tts_example/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/fake_tts.dart';

void main() {
  test('the samples cover Croatian and both Serbian scripts', () {
    expect(
      Sample.values,
      containsAll([
        Sample.croatian,
        Sample.serbianLatin,
        Sample.serbianCyrillic,
      ]),
    );
    expect(Sample.serbianCyrillic.language, Sample.serbianLatin.language);
    expect(Sample.serbianCyrillic.text, isNot(Sample.serbianLatin.text));
  });

  test('every sample has a language and a longer passage to read', () {
    for (final sample in Sample.values) {
      expect(sample.label, isNotEmpty);
      expect(sample.language, isNotEmpty);
      expect(
        sample.text.trim().split(RegExp(r'\s+')).length,
        greaterThanOrEqualTo(90),
        reason: sample.label,
      );
    }
  });

  group('speed measurement', () {
    late FakeTts fake;

    setUp(() {
      fake = FakeTts();
      TtsPlatform.instance = fake;
      FluentTts.resetForTesting();
    });

    tearDown(FluentTts.resetForTesting);

    Future<void> openPage(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(const MaterialApp(home: LanguageTestPage()));
      await tester.pumpAndSettle();
    }

    Slider speedBar(WidgetTester tester) =>
        tester.widget<Slider>(find.byType(Slider).first);

    Future<void> chooseRate(WidgetTester tester, double rate) async {
      final slider = speedBar(tester);
      slider.onChanged!(rate);
      slider.onChangeEnd!(rate);
      await tester.pumpAndSettle();
    }

    Future<void> startMeasurement(WidgetTester tester) async {
      await tester.tap(find.textContaining('Measure speed at'));
      await tester.pumpAndSettle();
    }

    for (final rate in [0.5, 1.0, 2.0]) {
      testWidgets('reads once at the selected $rate speed', (tester) async {
        await openPage(tester);
        await chooseRate(tester, rate);
        await startMeasurement(tester);

        final request = fake.requests.single;
        expect(request.options.rate, rate);
        expect(request.text, Sample.croatian.text);
        fake.emit(PlatformEventType.started, request.id);
        await tester.pump();
        // The measurement uses a real stopwatch, not the widget test clock.
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        fake.emit(PlatformEventType.completed, request.id);
        await tester.pumpAndSettle();

        expect(fake.requests, hasLength(1));
        expect(
          find.textContaining(
            'Speed bar at ${rate.toStringAsFixed(1)}×: text took ',
          ),
          findsOneWidget,
        );
        expect(find.text('Measuring…'), findsNothing);
      });
    }

    testWidgets('releasing the speed bar restarts at the new speed', (
      tester,
    ) async {
      await openPage(tester);
      await chooseRate(tester, 2.0);
      await startMeasurement(tester);
      final first = fake.requests.single;
      fake.emit(PlatformEventType.started, first.id);
      await tester.pump();

      speedBar(tester).onChanged!(1.5);
      await tester.pumpAndSettle();
      expect(fake.requests, hasLength(1));

      speedBar(tester).onChangeEnd!(1.5);
      await tester.pumpAndSettle();
      expect(fake.requests, hasLength(2));
      expect(fake.requests.last.options.rate, 1.5);
      expect(fake.requests.last.text, first.text);

      fake.emit(PlatformEventType.completed, first.id);
      await tester.pumpAndSettle();
      expect(find.text('Measuring…'), findsOneWidget);

      await tester.tap(find.text('Stop'));
      await tester.pumpAndSettle();
      expect(fake.requests, hasLength(2));
      expect(find.text('Measurement stopped.'), findsOneWidget);
    });

    testWidgets('changing language cancels without another run', (tester) async {
      await openPage(tester);
      await chooseRate(tester, 1.5);
      await startMeasurement(tester);

      await tester.tap(find.text('English'));
      await tester.pumpAndSettle();
      expect(fake.requests, hasLength(1));
      expect(find.text('Measuring…'), findsNothing);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        Sample.english.text,
      );
    });

    testWidgets('speech errors are shown and end the measurement', (
      tester,
    ) async {
      await openPage(tester);
      fake.speakError = const TtsException('test', 'Speech engine failed.');
      await startMeasurement(tester);

      expect(find.text('Speech engine failed.'), findsOneWidget);
      expect(find.text('Measure speed at 1.0×'), findsOneWidget);
    });
  });
}
