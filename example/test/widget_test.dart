// Present so that `flutter create .` does not generate its default widget
// test, which expects an app class this example does not have.
import 'package:fluent_tts_example/main.dart';
import 'package:flutter_test/flutter_test.dart';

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

  test('every sample has a language and something to read', () {
    for (final sample in Sample.values) {
      expect(sample.label, isNotEmpty);
      expect(sample.language, isNotEmpty);
      expect(sample.text.trim(), isNotEmpty);
    }
  });
}
