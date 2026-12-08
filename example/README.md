# fluent_tts_example

An interactive text-to-speech example with longer samples in Croatian,
Serbian (Latin and Cyrillic), Macedonian, English, German and Italian.
The multi-paragraph passages are loaded from `assets/sample_texts.json`,
bundled with the app for offline use. Each key matches a `Sample` enum name;
edit that file to change the texts without changing Dart code. The text
field remains editable after the samples have loaded. Loading failures
are shown in the status area and reading stays disabled.

Choose a language, voice and speed, then press **Play** to read the text.
**Measure speed** reads the text once at the speed selected on the speed
bar and reports its duration, without a separate normal-speed reference
reading. Releasing the speed bar at a new value during a measurement
restarts it from the beginning at that speed. **Stop** or selecting
another language cancels the measurement.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Learn Flutter](https://docs.flutter.dev/get-started/learn-flutter)
- [Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Flutter learning resources](https://docs.flutter.dev/reference/learning-resources)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.
