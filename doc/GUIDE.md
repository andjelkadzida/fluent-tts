# fluent_tts guide

The complete guide. For a short overview, see the [README](../README.md).

## Requirements

| | Minimum |
|---|---|
| Flutter | 3.47 |
| iOS | 13.0 |
| macOS | 10.15 |
| Android | API 24 (word events and precise resume need API 26) |
| Web | Any browser with the Web Speech API |
| Windows | Windows 10 or later (uses the built-in SAPI voices) |
| Linux | Speech Dispatcher (see below) |

Swift Package Manager is on by default. If it was switched off, turn it back
on:

```sh
flutter config --enable-swift-package-manager
```

Because there is no podspec, an app that has Swift Package Manager switched
off cannot use this plugin on iOS or macOS.

On Linux, building needs the Speech Dispatcher headers and running needs the
service, which most desktop distributions already ship:

```sh
sudo apt install libspeechd-dev speech-dispatcher        # Debian, Ubuntu
sudo dnf install speech-dispatcher-devel speech-dispatcher  # Fedora
```

## Usage

```dart
import 'package:fluent_tts/fluent_tts.dart';

// A singleton: FluentTts() always returns the same instance.
final tts = FluentTts();
tts.language = 'en';   // not needed with FluentTtsScope

// Speak and wait.
await tts.speak('Hello world').done;

// Options for every utterance that is given none. Speed is 1.0 until then.
tts.defaults = const SpeechOptions(rate: 1.2);

// Choose a voice and speed for this utterance only.
final voice = (await tts.voices(language: 'en')).first;
tts.speak(
  'A little faster, in a specific voice.',
  options: SpeechOptions(voice: voice, rate: 1.3),
);

// Queue instead of interrupting.
tts.speak('First.');
tts.speak('Second.', mode: QueueMode.add);

// Highlight words as they are spoken.
final utterance = tts.speak(article);
utterance.words.listen((w) => highlight(w.start, w.end));

// Controls.
await tts.pause();
await tts.resume();
await tts.stop();

// Render to a file instead of the speaker.
await tts.synthesizeToFile('Saved for later.', '$dir/clip.wav').done;
```

### When a language has no voice

fluent_tts makes sure a voice for the language exists before it speaks, so
text is never read out by the wrong language's voice. The language is the
app's (`tts.language`, kept up to date by `FluentTtsScope`) unless the
utterance names another.

When the app's language changes, speech in the old language is cancelled,
whether it is being spoken or waiting: the text belongs to the language the
app has just left. Speech that named a voice or another language of its own
keeps its place in the queue and carries on, and so does everything when
only the region or script changes.

Serbian, Montenegrin, Bosnian and Croatian voices can read each other's
languages, so on every platform an installed one is used when the exact one
is missing:

| The app asks for | Installed | What happens |
|---|---|---|
| Serbian | Serbian | The Serbian voice reads it. |
| Serbian | Bosnian (no Serbian) | The Bosnian voice reads it. Cyrillic is converted to Latin for it. |
| Croatian | Serbian (no Croatian) | The Serbian voice reads it. |
| Any of the four | none of the four | The utterance fails with a `VoiceUnavailableException`, and the user is shown how to install a voice. |
| Any other language | no voice for it | The same: it fails, and the user is shown how to install it. |

When several related voices are installed, the closest is used: for Serbian
that is Montenegrin, then Bosnian, then Croatian. `utterance.substituteVoice`
tells you which voice is reading, and `utterance.transliterated` whether the
script was converted.

Nothing opens by itself. The user gets a dialog, and its button takes them
to the right place: the speech engine's "install voice data" screen on
Android, Accessibility → Read & Speak on macOS, Speech settings on Windows.
On iOS, web and Linux no app can open that screen, so the dialog shows the
path to it instead.

`FluentTtsScope` from the quick start shows that dialog for you. It is in
the app's language when that is Serbian (Cyrillic or Latin), Croatian,
Bosnian or Montenegrin, and in English otherwise; pass your own
`MissingVoiceTexts` for any other language.

The dialog is drawn with Flutter's basic widgets, so it works under
`MaterialApp` (from either Material library), `CupertinoApp` and
`WidgetsApp` alike, and follows the device's light or dark mode. To show a
dialog in your app's own style, give the scope a `dialogBuilder`. It gets
the finished words, and its buttons close the dialog with the choice:

```dart
FluentTtsScope(
  dialogBuilder: (context, content) => AlertDialog(
    title: Text(content.title),
    content: Text('${content.message}\n\n${content.hint}'),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(MissingVoiceChoice.cancel),
        child: Text(content.cancelLabel),
      ),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(MissingVoiceChoice.install),
        child: Text(content.installLabel),
      ),
    ],
  ),
  child: HomePage(),
)
```

Without the scope, set the language and show the dialog yourself:

```dart
tts.language = 'sr';                 // what FluentTtsScope does for you

try {
  await tts.speak(text).done;
} on VoiceUnavailableException catch (error) {
  await showMissingVoiceDialog(context, error);
}
```

An utterance can always name its own language or voice, which wins over
the app's:

```dart
tts.speak('Hello', options: const SpeechOptions(language: 'en-US'));
```

To build your own UI, the pieces are `tts.openVoiceSettings()`,
`tts.canOpenVoiceSettings` and `tts.voiceInstallHint`.

To change the behaviour:

- `SpeechOptions(voiceFallback: ...)`: `automatic` (above), `askFirst` (use
  a related voice only after the user agreed: the dialog then also offers
  "Use Lana", and remembers the answer), `none` (never substitute) or
  `platformDefault` (let the platform read it with whatever it has).
- `tts.openSettingsWhenVoiceMissing = true` opens the settings without
  asking, once per language.
- `tts.relatedLanguages` is the table of which languages can stand in for
  which.

#### Adding a language family

The built-in table covers Serbian, Montenegrin, Bosnian and Croatian. Other
languages whose voices can read each other are added the same way: for each
language code, list the others in the order they should be tried.

```dart
tts.relatedLanguages = {
  ...FluentTts.defaultRelatedLanguages,
  'nb': ['nn', 'da'],   // Norwegian Bokmål: try Nynorsk, then Danish
  'nn': ['nb', 'da'],
};
```

Only list languages a speaker would accept hearing their text in, and whose
voices can read the same script. The conversion of Cyrillic to Latin is
built in for Serbian only. If you know such a pair well, a pull request that
adds it to the defaults is welcome.

To check before speaking:

```dart
await tts.languageStatus('sr');   // installed, downloadable or unavailable
await tts.isLanguageAvailable('sr');
await tts.defaultVoice();         // the voice of the app's language
await tts.defaultVoice(language: 'hr');
await tts.voices(language: 'sr', includeNotInstalled: true);
```

`downloadable` is reported on Android, where the engine lists voices whose
data has not been downloaded yet; they are left out of `voices()` unless you
ask, because they cannot speak.

Word offsets always refer to your original text, also when it was converted.

### Reading long texts

```dart
final utterance = tts.speak(article, startAt: bookmark);

tts.nextSentence();
tts.previousSentence();
tts.seek(offset);                                   // jump anywhere
tts.changeRate(rate);       // a slider's value; from the current word on
tts.changeVolume(volume);
tts.changePitch(pitch);
tts.changeOptions(const SpeechOptions(rate: 1.5));  // replace all options
final bookmark = tts.position;                      // where it is now

// A breath between two utterances.
tts.speak('Chapter one.');
tts.silence(const Duration(milliseconds: 600));
tts.speak('It was a dark night.', mode: QueueMode.add);
```

On platforms that do not report words (Linux, some browsers), `position` is
where speech last started, so these work sentence by sentence there.

### Media buttons

```dart
await tts.configureAudio(mediaControls: true, mediaTitle: 'Chapter 3');
```

Headset and Bluetooth play/pause buttons, and the system's media controls
(Control Center and the lock screen on iOS, the menu bar on macOS), then
pause and continue speech.

### Reading in the background

To keep reading when the app goes to the background or the screen turns off:

```dart
await tts.configureAudio(backgroundPlayback: true);
```

Both systems make an app declare that it does this, so there is one thing
to add per platform. If it is missing, that call fails with a `TtsException`
(`background_not_set_up`) whose message is the exact text to add, so you
find out at once rather than when a user locks their phone.

**Android**, in `android/app/src/main/AndroidManifest.xml`:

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

While reading, Android shows a notification with the title and a pause/play
button; that notification is what keeps the app alive. Its button is
labelled in the device's language when that is Serbian (Cyrillic or Latin),
Croatian, Bosnian, German or Italian, and in English otherwise. Android's rules
bring a few things with it:

- Reading has to **start while the app is on screen**. Android does not let
  an app that is already in the background begin it.
- On Android 13 and later the notification is only visible if the app has
  the notification permission (`POST_NOTIFICATIONS`). Reading continues
  either way.
- Google Play asks apps that use a media-playback foreground service to say
  so in the Play Console.

These entries are not in the plugin's own manifest on purpose: apps that
never read in the background should not carry the permissions or the Play
declaration.

**iOS**, in `ios/Runner/Info.plist`:

```xml
<key>UIBackgroundModes</key>
<array>
    <string>audio</string>
</array>
```

### Android speech engines

```dart
final engines = await tts.engines();      // Google, Samsung, ...
final systemDefault = engines.firstWhere((e) => e.isDefault);
await tts.setEngine(engines.first.id);
```

### Saving to a file

```dart
// A bare file name goes into the app's own files folder.
final render = tts.synthesizeToFile('Saved for later.', 'clip.wav');
await render.done;
print(render.filePath);   // the full path it was written to

// Or say exactly where.
tts.synthesizeToFile('Saved for later.', '$dir/clip.wav');
```

Available on iOS, macOS, Android and Windows. Windows has no files folder
of the app's own, so it needs the full path.

### Full control of the iOS audio session

The defaults cover reading aloud. For an app that also records, needs
Bluetooth routing or a particular mode, spell the session out; it replaces
what `respectSilentMode` and `otherAudio` would have chosen on iOS:

```dart
await tts.configureAudio(
  iosSession: const IosAudioSession(
    category: IosAudioCategory.playAndRecord,
    options: {IosAudioOption.allowBluetooth, IosAudioOption.defaultToSpeaker},
    mode: IosAudioMode.voiceChat,
  ),
);

await tts.configureAudio(iosSession: IosAudioSession.automatic);   // undo
```

### Navigation prompts on Android

```dart
await tts.configureAudio(navigationGuidance: true);
```

Speech is then announced to Android as turn-by-turn guidance instead of
media. It still plays at the media volume.

### Coming from flutter_tts

Change the import and keep your code:

```dart
// import 'package:flutter_tts/flutter_tts.dart';
import 'package:fluent_tts/flutter_tts_compat.dart';

final flutterTts = FlutterTts();
await flutterTts.setLanguage('en-US');
await flutterTts.setSpeechRate(0.5);
await flutterTts.speak('Hello');
```

Every `FlutterTts` method and enum is there, so the app compiles as it is.
Two things behave differently: a paused utterance is continued with
`resume()` instead of a second `speak`, and `setSharedInstance` and
`autoStopSharedSession` do nothing, because silent mode and other apps'
audio are handled for you. Move to `FluentTts` when convenient.

### Silent mode and other audio

Nothing to do for the common case: speech is audible in silent mode, and
other apps' audio is lowered while it plays and restored afterwards.

- **iOS:** the plugin selects the `playback` audio category before speaking,
  which the silent switch does not mute.
- **Android:** speech uses the media stream, which silent and vibrate modes do
  not mute.
- **Phone calls and other interruptions** pause speech, and it continues when
  the system hands the audio back.

`configureAudio` only changes the settings you pass; the rest keep their
value. `tts.audioConfig` shows what is in effect.

```dart
// Opt out: stay quiet when the phone is on silent.
await tts.configureAudio(respectSilentMode: true);

// Other apps' audio: duck (default), mix, or interrupt.
await tts.configureAudio(otherAudio: OtherAudio.interrupt);

// iOS: another plugin owns the audio session; leave it alone.
await tts.configureAudio(manageAudioSession: false);
```

The one thing that does mute speech is a media volume of zero. The plugin
never switches to another volume stream to get around that. Instead it tells
you, so you can tell the user:

- the utterance reports a `SpeechMuted` event before it starts (Android, iOS);
- on Android the system volume slider is shown, so the user sees the cause
  (turn off with `showVolumePanelWhenMuted: false`);
- `await tts.outputVolume()` returns the current level (0.0 to 1.0) if you
  want to check before speaking.

```dart
tts.events.listen((event) {
  if (event is SpeechMuted) {
    showSnackBar('Volume is at zero. Turn it up to hear this.');
  }
});
```

### Events

Every utterance has its own `events` stream, and `FluentTts.events` carries
all of them. `SpeechEvent` is sealed, so the compiler checks your `switch`:

```dart
utterance.events.listen((event) {
  switch (event) {
    case SpeechStarted():   ...
    case SpeechMuted():     ...
    case SpeechWord():      ...
    case SpeechPaused():    ...
    case SpeechResumed():   ...
    case SpeechCompleted(): ...
    case SpeechCancelled(): ...
    case SpeechFailed(:final error): ...   // may be a VoiceUnavailableException
  }
});
```

`utterance.done` completes with `SpeechOutcome.completed` or
`SpeechOutcome.cancelled`, and throws `TtsException` if the engine failed.

## Compared with flutter_tts

| | flutter_tts | fluent_tts |
|---|---|---|
| Wait for speech to finish | opt-in global flag | `await utterance.done` |
| Options | global, mutable | per utterance |
| Normal speed | differs by platform | `1.0` everywhere |
| Events | untyped handler setters | sealed classes, per-utterance streams |
| Android `<queries>` entry | added by hand | bundled |
| Silent mode on iOS | needs audio-category setup | audible by default |
| Word offsets after an Android pause | shift; tracked by the app | always refer to the full text |
| Language without a voice | read by the default voice | clear error, settings, or a related voice |
| Sentence skipping, seeking, mid-speech speed change | no | yes |
| Media buttons | no | yes |
| Keeps reading in the background on Android | no | yes (opt-in foreground service) |
| Linux | not listed | supported |
| Android engine choice | yes | yes |
| iOS audio session | category, options, mode | automatic by default; category, options, mode on request |
| Navigation audio on Android, default engine and voice | yes | yes |
| Downloadable-voice check, save by file name | yes | yes |
| Oldest Android | API 21 | API 24 |
| Apps still on CocoaPods | supported | not supported (Swift Package Manager only) |

Based on flutter_tts 4.2.5's pub.dev page. It is a mature package with a long
track record; fluent_tts is new and has had far less real-world use.

## Design

```
FluentTts (singleton)      queue, flush/add, events, voice cache, audio config
      │
TtsPlatform (interface)    one utterance at a time; no queue
      │
      ├── MethodChannelTts ── Android · iOS/macOS · Windows · Linux
      └── FluentTtsWeb     ── Web Speech API, directly in Dart
```

- **One queue, in Dart.** Platforms only ever speak one utterance. Queueing,
  flushing and per-utterance options are implemented once and behave the same
  everywhere.
- **Singletons where there is one of something.** `FluentTts()` and
  `FluentTts.instance` return the same object. On Android and iOS/macOS one
  `SpeechEngine` per process owns the platform synthesizer; the plugin class
  Flutter creates per Flutter engine is only a channel adapter.
- **Little repeated work.** The voice list is read once (`voices(refresh:
  true)` re-reads it), and voice, speed, pitch and volume are only sent to the
  platform when they differ from the previous utterance.
- **One written contract.** The channel protocol the four native
  implementations follow is in [`PROTOCOL.md`](PROTOCOL.md).

### Testing your app

No channel mocking is needed. Replace the platform with a fake before the
first use of `FluentTts`:

```dart
class FakeTts extends TtsPlatform { /* record calls, emit events */ }

setUp(() {
  TtsPlatform.instance = FakeTts();
  FluentTts.resetForTesting();
});
```

The plugin's own tests (`test/fluent_tts_test.dart`) contain a complete fake.

## What works where

| | iOS | macOS | Android | Web | Windows | Linux |
|---|---|---|---|---|---|---|
| Speak, queue, stop | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Pause / resume | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Voices, speed, pitch, volume | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Word events | ✓ | ✓ | API 26+ | browser-dependent | ✓ | – |
| Synthesis to file | ✓ | ✓ | ✓ | – | ✓ | – |
| Silent-mode and other-audio control | ✓ | n/a | ✓ | n/a | n/a | n/a |
| Pauses for phone calls, then continues | ✓ | n/a | ✓ | n/a | n/a | n/a |
| Zero-volume warning | ✓ | – | ✓ | – | – | – |
| Missing-voice check | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Related voice for Serbian, Montenegrin, Bosnian, Croatian | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Open the voice settings from a button | path shown | ✓ | ✓ | path shown | ✓ | path shown |
| Downloadable-voice detection | – | – | ✓ | – | – | – |
| Default voice (of the app's language) | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Save by file name only | ✓ | ✓ | ✓ | – | – | – |
| Sentence skipping, seeking, silence | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Media buttons | ✓ | ✓ | ✓ | – | – | – |
| Reading in the background | ✓ | n/a | ✓ | – | n/a | n/a |
| Engine choice | – | – | ✓ | – | – | – |

## Platform notes

- **Speed.** `rate` is a multiplier of normal speed. On Android and web the
  platform takes a multiplier directly. On Windows the conversion follows
  SAPI's defined scale. On Linux it inverts the mapping of Speech Dispatcher's
  default voice module (espeak-ng), which tops out at about 2.6×. On iOS and
  macOS Apple does not document the scale, so values other than 1.0 are an
  approximation there; the example app's **Measure speed** button shows what
  a device really does, and an integration test checks 2.0× on every platform.
- **Android pause** continues from the last word the engine announced. For
  engines that announce no words, the text is spoken a few sentences at a
  time and the position is estimated, so a pause repeats at most a sentence
  or two.
- **Voice gender** is reported on Apple platforms and Windows only.
- **Files:** Android and Windows write WAV; Apple platforms choose the
  container from the file extension (`.wav` or `.caf`). Rendering takes its
  turn in the queue.
- **Web:** browsers only allow speech after the user has interacted with the
  page, and voices differ by browser. Pausing does not use the browser's own
  pause, which Chrome on Android lacks and other browsers get wrong: speech
  is stopped and continues from the word it had reached, or from an estimate
  in browsers that report no words. Long texts are spoken in sentence-sized
  pieces, because desktop Chrome cuts off long single utterances with some
  voices.
- **Windows:** lists both the classic SAPI voices and the newer OneCore
  voices that Windows 10 and 11 install per language (reported as
  `enhanced`). Narrator's "natural" voices are not available: Windows does
  not expose them to applications.
- **Linux:** a voice chosen for one utterance stays selected until another
  voice or language is requested. Pitch is approximate. Text is sent to
  Speech Dispatcher one sentence at a time; pausing stops speech, and
  resuming repeats the sentence it stopped in.
- **Several Flutter engines** in one app (background isolates, add-to-app)
  take turns on Android and Apple platforms: an utterance from one engine
  waits for the other engine's utterance to finish.

## Verification

What has been checked, so you know what to trust:

| | Status |
|---|---|
| Dart (queue, voices, fallback, dialog texts) | Unit tests pass |
| macOS | Built and spoke (an earlier version) |
| Linux plugin | Compiles (syntax and types) against the real Flutter and Speech Dispatcher headers; not run |
| Windows plugin | Compiles (syntax and types) against the real Flutter headers, with stand-ins for the Windows SDK; not run |
| iOS, Android, Web | Not yet built or run by the author |

Two things close the gap, and both are in this repository:

- `.github/workflows/ci.yml` analyzes, runs the Dart tests and builds the
  example for all six platforms on every push.
- `example/integration_test/` speaks through the real engine and checks
  events, word offsets, queue order, stop, pause/resume and speed:

  ```sh
  cd example
  flutter test integration_test -d <device>
  ```

## Running the example

The example ships without generated platform folders. Create them once:

```sh
cd example
flutter create --platforms=ios,macos,android,web,windows,linux .
flutter run
```
