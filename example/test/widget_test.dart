import 'dart:convert';

import 'package:fluent_tts/fluent_tts.dart';
import 'package:fluent_tts_example/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/fake_tts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Map<String, String> sampleTexts;

  setUpAll(() async {
    sampleTexts = Map<String, String>.from(
      jsonDecode(await rootBundle.loadString('assets/sample_texts.json')),
    );
  });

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
    expect(
      sampleTexts[Sample.serbianCyrillic.name],
      isNot(sampleTexts[Sample.serbianLatin.name]),
    );
  });

  test('every sample has a language and a longer passage to read', () {
    expect(
      sampleTexts.keys,
      unorderedEquals(Sample.values.map((sample) => sample.name)),
    );
    for (final sample in Sample.values) {
      expect(sample.label, isNotEmpty);
      expect(sample.language, isNotEmpty);
      expect(
        sampleTexts[sample.name]!.trim().split(RegExp(r'\s+')).length,
        greaterThanOrEqualTo(350),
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

    Future<void> settle(WidgetTester tester) async {
      await tester.pump();
      await tester.runAsync(() => pumpEventQueue());
      await tester.pumpAndSettle();
    }

    Future<void> openPage(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(const MaterialApp(home: LanguageTestPage()));
      await settle(tester);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        sampleTexts[Sample.croatian.name],
      );
    }

    Slider speedBar(WidgetTester tester) =>
        tester.widget<Slider>(find.byType(Slider).first);

    Future<void> chooseRate(WidgetTester tester, double rate) async {
      final slider = speedBar(tester);
      slider.onChanged!(rate);
      slider.onChangeEnd!(rate);
      await settle(tester);
    }

    Future<void> startMeasurement(WidgetTester tester) async {
      await tester.tap(find.textContaining('Measure speed at'));
      await settle(tester);
    }

    for (final rate in [0.5, 1.0, 2.0]) {
      testWidgets('reads once at the selected $rate speed', (tester) async {
        await openPage(tester);
        await chooseRate(tester, rate);
        await startMeasurement(tester);

        final request = fake.requests.single;
        expect(request.options.rate, rate);
        expect(request.text, sampleTexts[Sample.croatian.name]);
        fake.emit(PlatformEventType.started, request.id);
        await tester.pump();
        // The measurement uses a real stopwatch, not the widget test clock.
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        fake.emit(PlatformEventType.completed, request.id);
        await settle(tester);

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
      await settle(tester);
      expect(fake.requests, hasLength(1));

      speedBar(tester).onChangeEnd!(1.5);
      await settle(tester);
      expect(fake.requests, hasLength(2));
      expect(fake.requests.last.options.rate, 1.5);
      expect(fake.requests.last.text, first.text);

      fake.emit(PlatformEventType.completed, first.id);
      await settle(tester);
      expect(find.text('Measuring…'), findsOneWidget);

      await tester.tap(find.text('Stop'));
      await settle(tester);
      expect(fake.requests, hasLength(2));
      expect(find.text('Measurement stopped.'), findsOneWidget);
    });

    testWidgets('changing language cancels without another run', (tester) async {
      await openPage(tester);
      await chooseRate(tester, 1.5);
      await startMeasurement(tester);

      await tester.tap(find.text('English'));
      await settle(tester);
      expect(fake.requests, hasLength(1));
      expect(find.text('Measuring…'), findsNothing);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        sampleTexts[Sample.english.name],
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
