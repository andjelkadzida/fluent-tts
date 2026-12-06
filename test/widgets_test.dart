import 'package:fluent_tts/fluent_tts.dart';
import 'package:fluent_tts/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_tts.dart';

void main() {
  const english = Voice(id: 'en1', name: 'Samantha', locale: 'en-US');
  const croatian = Voice(id: 'lana', name: 'Lana', locale: 'hr-HR');

  late FakeTts fake;

  setUp(() {
    fake = FakeTts();
    TtsPlatform.instance = fake;
    FluentTts.resetForTesting();
  });

  tearDown(FluentTts.resetForTesting);

  group('app language', () {
    test('speak without options uses FluentTts.language', () async {
      fake.installed = const [english, croatian];
      final tts = FluentTts()..language = 'sr';

      // The app is in Serbian; Croatian is installed: one line is enough.
      final utterance = tts.speak('Добар дан');
      await pumpEventQueue();
      expect(utterance.options.language, 'sr');
      expect(utterance.substituteVoice, croatian);
      expect(fake.requests.single.text, 'Dobar dan');
    });

    test('a language or voice named by the utterance wins', () async {
      fake.installed = const [english, croatian];
      final tts = FluentTts()..language = 'sr';

      final inEnglish = tts.speak(
        'Hello',
        options: const SpeechOptions(language: 'en-US'),
      );
      expect(inEnglish.options.language, 'en-US');

      final withVoice = tts.speak(
        'Hello',
        options: const SpeechOptions(voice: english),
      );
      expect(withVoice.options.language, isNull);
      expect(fake.requests.last.options.voice, english);
    });

    test('without an app language the platform default is used', () {
      final utterance = FluentTts().speak('Hello');
      expect(utterance.options.language, isNull);
      expect(fake.requests.single.options.language, isNull);
    });
  });

  group('dialog texts', () {
    test('are picked by language and script', () {
      MissingVoiceTexts of(
        String language, {
        String? script,
        String? country,
      }) => MissingVoiceTexts.forLocale(
        Locale.fromSubtags(
          languageCode: language,
          scriptCode: script,
          countryCode: country,
        ),
      );

      expect(of('en').title, 'Voice not installed');
      expect(of('fr'), same(MissingVoiceTexts.english));
      expect(
        MissingVoiceTexts.forLocale(null),
        same(MissingVoiceTexts.english),
      );

      expect(of('sr').title, 'Глас није инсталиран');
      expect(of('sr', script: 'Latn').title, 'Glas nije instaliran');
      expect(of('sr', script: 'Latn').cancel, 'Otkaži');
      expect(of('hr').cancel, 'Odustani');
      expect(of('bs').cancel, 'Otkaži');
      expect(of('sr', country: 'ME'), same(MissingVoiceTexts.montenegrin));
      expect(of('cnr'), same(MissingVoiceTexts.montenegrin));
    });

    test('name the languages they know and quote the rest', () {
      const sr = MissingVoiceTexts.serbianCyrillic;
      expect(sr.languageLabel('hr-HR'), 'хрватски језик');
      expect(sr.languageLabel('fr-FR'), 'језик „fr-FR“');
      expect(
        MissingVoiceTexts.serbianLatin.languageLabel('sr'),
        'srpski jezik',
      );
      expect(MissingVoiceTexts.english.languageLabel('sr-RS'), 'Serbian');
      expect(MissingVoiceTexts.english.languageLabel('fr-FR'), 'fr-FR');
    });

    test('every built-in set has a hint for every platform', () {
      for (final texts in [
        MissingVoiceTexts.english,
        MissingVoiceTexts.serbianCyrillic,
        MissingVoiceTexts.serbianLatin,
        MissingVoiceTexts.croatian,
        MissingVoiceTexts.bosnian,
        MissingVoiceTexts.montenegrin,
      ]) {
        expect(
          texts.installHints.keys,
          containsAll(['ios', 'macos', 'android', 'windows', 'linux', 'web']),
        );
        expect(texts.installHint, isNotEmpty);
      }
    });
  });

  group('FluentTtsScope', () {
    testWidgets('sets the app language and offers the voice settings', (
      tester,
    ) async {
      fake.installed = const [english];
      await tester.pumpWidget(
        const MaterialApp(
          home: FluentTtsScope(
            language: 'fr-FR',
            child: Scaffold(body: Text('app')),
          ),
        ),
      );
      expect(FluentTts().language, 'fr-FR');

      // One line, no options: French has no voice here.
      final utterance = FluentTts().speak('Bonjour');
      await tester.pumpAndSettle();
      expect(utterance.isFinished, isTrue);
      expect(find.text('Voice not installed'), findsOneWidget);
      expect(fake.log, isNot(contains('openVoiceSettings'))); // not yet

      await tester.tap(find.text('Open voice settings'));
      await tester.pumpAndSettle();
      expect(fake.log, contains('openVoiceSettings'));
      expect(find.text('Voice not installed'), findsNothing);
    });

    testWidgets('follows the language the app is displayed in', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: FluentTtsScope(child: Scaffold(body: Text('app'))),
        ),
      );
      // A MaterialApp with no locales of its own is in American English.
      expect(FluentTts().language, 'en-US');
    });
  });
}
