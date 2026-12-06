/// Typed, awaitable text-to-speech for Flutter.
///
/// ```dart
/// final tts = FluentTts();
/// await tts.speak('Hello world').done;
/// ```
library;

export 'src/models.dart';
export 'src/platform.dart';
export 'src/transliteration.dart';
export 'src/tts.dart';
