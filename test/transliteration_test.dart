import 'package:fluent_tts/src/text_chunks.dart';
import 'package:fluent_tts/src/transliteration.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('serbianCyrillicToLatin', () {
    test('converts every letter, including the digraphs', () {
      expect(
        serbianCyrillicToLatin('Чаша, шума, жаба, ђак и ћуп.').text,
        'Čaša, šuma, žaba, đak i ćup.',
      );
      expect(
        serbianCyrillicToLatin('Љубав и њива, џак.').text,
        'Ljubav i njiva, džak.',
      );
    });

    test('leaves everything else untouched', () {
      const mixed = 'Wi-Fi 5 GHz, 100 %';
      expect(serbianCyrillicToLatin(mixed).text, mixed);
      expect(containsCyrillic(mixed), isFalse);
      expect(containsCyrillic('Wi-Fi и интернет'), isTrue);
    });

    test('maps positions in the result back to the original', () {
      const original = 'Љубав њива';
      final converted = serbianCyrillicToLatin(original);
      expect(converted.text, 'Ljubav njiva');
      expect(converted.toOriginal(0), 0); // L -> Љ
      expect(converted.toOriginal(1), 0); // j -> Љ
      expect(converted.toOriginal(2), 1); // u -> у
      expect(converted.toOriginal(7), 6); // n -> њ
      expect(converted.toOriginal(12), original.length); // one past the end
      expect(converted.toOriginal(99), original.length); // clamped
    });
  });

  group('sentenceStarts', () {
    test('finds where sentences begin', () {
      expect(sentenceStarts('One. Two! Three?'), [0, 5, 10]);
      expect(sentenceStarts('  Hi there.  Bye.'), [2, 13]);
      expect(sentenceStarts('No end'), [0]);
      expect(sentenceStarts('   '), isEmpty);
    });

    test('is not fooled by ellipses and decimals', () {
      expect(sentenceStarts('Wait... what? 3.14 is pi.\nNew line'), [
        0,
        8,
        14,
        26,
      ]);
    });
  });
}
