# fluent_tts

[![pub package](https://img.shields.io/pub/v/fluent_tts.svg)](https://pub.dev/packages/fluent_tts)

A Flutter plugin for text to speech that needs no setup. It speaks in your
app's language on iOS, macOS, Android, Web, Windows and Linux.

## Features

- ✅ Android, iOS, macOS, Web, Windows & Linux
  - ✅ speak, queue, stop
  - ✅ pause and resume
  - ✅ get voices and languages
  - ✅ set voice, language, speed, pitch and volume for each utterance
  - ✅ await the end of speech
  - ✅ speak in the app's language automatically
  - ✅ use an installed Serbian, Montenegrin, Bosnian or Croatian voice for any of the four, with Cyrillic converted to Latin
  - ✅ missing-voice dialog in Serbian, Croatian, Bosnian, Montenegrin and English
  - ✅ next sentence, previous sentence, seek
  - ✅ change speed, volume or pitch while speaking
  - ✅ default options, set once for every utterance
  - ✅ silence between utterances
  - ✅ is language available
  - ✅ get the default voice: the voice of the app's language
- ✅ Android, iOS, macOS, Web & Windows
  - ✅ word events for highlighting (Android 26+; depends on the browser on Web)
- ✅ Android, iOS, macOS & Windows
  - ✅ synthesize to file
- ✅ Android, iOS & macOS
  - ✅ pause and play from headset, Bluetooth and system media controls
- ✅ Android, macOS & Windows
  - ✅ open the system's voice settings from a button
- ✅ Android & iOS
  - ✅ audible in silent mode
  - ✅ lower, mix with or pause other apps' audio
  - ✅ pause for phone calls and continue afterwards
  - ✅ warn when the volume is at zero
  - ✅ keep reading in the background
- ✅ Android
  - ✅ get and set the speech engine
  - ✅ detect voices that still have to be downloaded
  - ✅ navigation guidance audio
- ✅ iOS
  - ✅ full control of the audio session (category, options, mode)

## Usage

Add the package:

```sh
flutter pub add fluent_tts
```

Wrap your app once:

```dart
import 'package:fluent_tts/fluent_tts.dart';
import 'package:fluent_tts/widgets.dart';

MaterialApp(home: FluentTtsScope(child: HomePage()));
```

This works under any app widget: `MaterialApp` from either Material
library, `CupertinoApp` or `WidgetsApp`. Requires Flutter 3.47 or later.

Speak, from anywhere:

```dart
FluentTts().speak('Dobar dan!');
```

That is all the code there is to write. The sections below are what each
platform needs, which is very little, and what else you can do.

## macOS

```
macOS 10.15 or later
```

Nothing to add. The plugin is a Swift package, so there is no CocoaPods
step.

## Web

Any browser with the Web Speech API. Nothing to add.

Browsers only allow speech after the user has interacted with the page, and
the voices on offer differ by browser. Word events are only sent by browsers
that report them.

## Android

**Minimum SDK**

```groovy
minSdk = 24
```

Nothing else to add: the `<queries>` entry that lets an app see the speech
engine on Android 11 and later ships with the plugin.

**Reading in the background (optional)**

Only if you call `configureAudio(backgroundPlayback: true)`, add this to
`android/app/src/main/AndroidManifest.xml`:

```xml
<manifest ...>
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE" />
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK" />

    <application ...>
        <service
            android:name="dev.fluenttts.SpeechService"
            android:exported="false"
            android:foregroundServiceType="mediaPlayback" />
    </application>
</manifest>
```

If it is missing, that call fails with an error whose message is the text to
add.

### Pausing on Android

Android's speech engine has no pause. The plugin stops it and continues from
the word it had reached, so `pause()` and `resume()` work as on the other
platforms, and word offsets keep referring to your original text.

```dart
await tts.pause();
await tts.resume();
```

## iOS

```
iOS 13.0 or later
```

Nothing to add. There is no CocoaPods step, and no audio-category code to
write: speech is audible with the silent switch on, other apps' audio is
lowered while speaking and restored afterwards, and a phone call pauses
speech until it is over.

**Requires Swift Package Manager**, which Flutter has on by default. If it
was switched off, turn it back on:

```sh
flutter config --enable-swift-package-manager
```

**Reading in the background (optional)**

Only if you call `configureAudio(backgroundPlayback: true)`, add this to
`ios/Runner/Info.plist`:

```xml
<key>UIBackgroundModes</key>
<array>
    <string>audio</string>
</array>
```

**A different audio session (optional)**

```dart
await tts.configureAudio(
  iosSession: const IosAudioSession(
    category: IosAudioCategory.playAndRecord,
    options: {IosAudioOption.allowBluetooth, IosAudioOption.defaultToSpeaker},
    mode: IosAudioMode.voiceChat,
  ),
);
```

## Windows

Windows 10 or later. Nothing to add. Uses the voices installed in Windows.

## Linux

Uses Speech Dispatcher, which most desktop distributions already have. To
build, install its headers:

```sh
sudo apt install libspeechd-dev speech-dispatcher           # Debian, Ubuntu
sudo dnf install speech-dispatcher-devel speech-dispatcher  # Fedora
```

### speak, stop, voices, languages…

```dart
final tts = FluentTts();

// Speak. Without options, in the app's language at normal speed.
tts.speak('Hello World');

// Options for every utterance that is given none.
tts.defaults = const SpeechOptions(rate: 1.2);

// Wait until it has been spoken.
await tts.speak('Hello World').done;

// Voice, speed, pitch and volume belong to the utterance.
final voices = await tts.voices(language: 'en');
tts.speak(
  'Hello World',
  options: SpeechOptions(voice: voices.first, rate: 1.2, pitch: 1.0, volume: 0.8),
);

// A language instead of a voice.
tts.speak('Bonjour', options: const SpeechOptions(language: 'fr-FR'));

// Queue instead of interrupting, with a breath in between.
tts.speak('First.');
tts.silence(const Duration(milliseconds: 500));
tts.speak('Second.', mode: QueueMode.add);

await tts.pause();
await tts.resume();
await tts.stop();

// Reading controls.
tts.nextSentence();
tts.previousSentence();
tts.seek(120);                                      // offset in the text
tts.changeRate(rate);       // a slider's value; from the current word on
tts.changeVolume(volume);
tts.changePitch(pitch);
tts.changeOptions(const SpeechOptions(rate: 1.5));  // replace all options
final bookmark = tts.position;

// Voices and languages.
final allVoices = await tts.voices();
final languages = await tts.languages();
final isAvailable = await tts.isLanguageAvailable('sr');
final status = await tts.languageStatus('sr');  // installed, downloadable, unavailable
final defaultVoice = await tts.defaultVoice();   // of the app's language
final croatian = await tts.defaultVoice(language: 'hr');

// iOS, macOS, Android, Windows (Windows needs a full path)
final render = tts.synthesizeToFile('Hello World', 'hello.wav');
await render.done;
print(render.filePath);

// iOS, Android
await tts.configureAudio(otherAudio: OtherAudio.duck);  // or mix, interrupt
await tts.configureAudio(respectSilentMode: true);
await tts.configureAudio(mediaControls: true, mediaTitle: 'Chapter 3');
await tts.configureAudio(backgroundPlayback: true);
final volume = await tts.outputVolume();

// Android
final engines = await tts.engines();
await tts.setEngine(engines.first.id);
await tts.configureAudio(navigationGuidance: true);

// Android, macOS, Windows
await tts.openVoiceSettings();
```

### Listening for speech events

Every utterance has its own events, and `tts.events` carries all of them.

```dart
final utterance = tts.speak('Hello World');

utterance.events.listen((event) {
  setState(() {
    switch (event) {
      case SpeechStarted():
        ttsState = TtsState.playing;
      case SpeechWord(:final start, :final end, :final word):
        highlight(start, end);
      case SpeechPaused():
        ttsState = TtsState.paused;
      case SpeechResumed():
        ttsState = TtsState.playing;
      case SpeechCompleted():
        ttsState = TtsState.stopped;
      case SpeechCancelled():
        ttsState = TtsState.stopped;
      case SpeechMuted():
        showMessage('Volume is at zero');
      case SpeechFailed(:final error):
        showMessage(error.message);
    }
  });
});

// Or just the words.
utterance.words.listen((word) => highlight(word.start, word.end));
```

`TtsState`, `highlight` and `showMessage` are yours; the event classes are
the plugin's.

### When a language has no voice

Text is never read out by the wrong language's voice.

- If the app is in Serbian, Montenegrin, Bosnian or Croatian and a voice for
  any of those four is installed, that voice reads it. Serbian Cyrillic is
  converted to Latin for a voice that needs it, and word offsets still refer
  to your text.
- Otherwise the user gets a dialog, in their language, whose button takes
  them to the screen where voices are installed. Nothing opens until they
  press it. The dialog needs nothing from the app's design library; pass
  `dialogBuilder` to `FluentTtsScope` to show your own instead.

`FluentTtsScope` does both for you. To handle it yourself:

```dart
tts.language = 'sr';

try {
  await tts.speak('Добар дан').done;
} on VoiceUnavailableException catch (error) {
  await showMissingVoiceDialog(context, error);
}
```
## Status

This is a new package. The Dart tests pass and it has been run on macOS, iOS, Android, Windows and Web.
The web example is deployed to [GitHub Pages](https://andjelkadzida.github.io/fluent-tts/).
The Linux code has not yet been tested by the author; please report what you find.

## Getting Started

The [example](example) app lets you try voices, speed, volume, pause, and
sentence skipping in Croatian and Serbian.

The [guide](doc/GUIDE.md) covers everything in detail: audio behaviour,
missing voices, reading in the background, testing your app with a fake
platform, and what works on which platform.
