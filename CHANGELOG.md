## 0.1.0

Initial release.

- Text-to-speech for iOS, macOS, Android, web, Windows and Linux. iOS and
  macOS use Swift Package Manager; no CocoaPods.
- `FluentTtsScope`: wrap the app once and `FluentTts().speak(text)` speaks in
  the app's language.
- Speak, queue, stop, pause and resume on every platform, with silences
  between utterances.
- Reading controls: next and previous sentence, seek, position, and changing
  speed or voice while speaking.
- Word events for highlighting, and events for started, paused, resumed,
  completed, cancelled and failed.
- Voices and languages: list them, check availability, choose voice,
  language, speed, pitch and volume per utterance. Default voice, voices that
  still need downloading and engine selection where the platform has them.
- Serbian, Croatian, Bosnian and Montenegrin: an installed voice for any of
  the four reads all four, with Serbian Cyrillic converted to Latin.
- Missing voices: the utterance fails with `VoiceUnavailableException`
  instead of being read by an unrelated voice. A built-in dialog in Serbian,
  Croatian, Bosnian, Montenegrin and English offers a voice-settings button
  on Android, macOS and Windows, and shows installation instructions
  elsewhere.
- Audio on iOS and Android: audible in silent mode, lowers or mixes with
  other apps' audio, pauses for phone calls, reports when the volume is at
  zero, optional background reading and media controls.
- Synthesis to a file on iOS, macOS and Android.
- `package:fluent_tts/flutter_tts_compat.dart` for switching from
  flutter_tts by changing an import.
- A `TtsPlatform` interface for testing apps against a fake platform.

Requires Flutter 3.47 and Dart 3.13. The widgets use `package:material_ui`,
so the app's `MaterialApp` has to come from it as well.
