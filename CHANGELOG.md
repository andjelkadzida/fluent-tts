## 0.11.0

- **Changed:** the widgets (`FluentTtsScope`, `MissingVoicePrompt`,
  `showMissingVoiceDialog`) are built with `package:material_ui`, which
  replaces the deprecated `package:flutter/material.dart`. The app's
  `MaterialApp` has to come from `package:material_ui/material_ui.dart` too;
  under a `MaterialApp` from `package:flutter/material.dart` the dialog fails
  with "No MaterialLocalizations found". To migrate an app, run
  `flutter pub add material_ui` and
  `dart fix --apply --code=migrate_design_widgets`.
- **Changed:** requires Flutter 3.47 and Dart 3.13, the minimum for
  `material_ui`.
- **Fixed:** an utterance's `done` future completed before `events` had
  delivered its final event, so a listener that stopped after `await done`
  could miss it.
- **Fixed (Linux):** pausing did not stop speech with espeak-ng, and after
  such a pause every later utterance stayed silent. Pausing now stops speech
  and resuming repeats the sentence it stopped in; text is sent to Speech
  Dispatcher one sentence at a time.

## 0.10.0

- `configureAudio(backgroundPlayback: true)` keeps reading when the app is in
  the background. On Android it runs a foreground service with a
  notification and a pause/play button; on iOS it relies on the `audio`
  background mode. Both need a declaration in the app (see the README); when
  it is missing the call fails with `background_not_set_up` and the exact
  text to add. Nothing changes for apps that do not turn it on.
- `configureAudio` no longer keeps a setting the platform refused.

## 0.9.0

- `FluentTtsScope`: wrap the app in it once and `FluentTts().speak(text)` is
  all that is left to write. It keeps `FluentTts.language` in step with the
  app's language and shows the missing-voice dialog by itself.
- `FluentTts.language`: the language of every utterance that names neither a
  voice nor a language, so the voice check and the related-voice rule apply
  to a plain `speak(text)`.
- The missing-voice dialog is built in for Serbian (Cyrillic and Latin),
  Croatian, Bosnian, Montenegrin and English, chosen from the app's
  language. `MissingVoiceTexts` supplies the words for any other language.
  **Changed:** `showMissingVoiceDialog` takes `texts:` instead of separate
  string parameters.
- The README starts with a three-step quick start.

## 0.8.0

- **Changed:** an installed Serbian, Montenegrin, Bosnian or Croatian voice
  now reads any of those four languages automatically on every platform, not
  only on iOS and macOS. An app in Serbian on a device with only Bosnian
  installed is read by the Bosnian voice.
- `VoiceFallback.related` is gone (it is what `automatic` now does). The
  earlier "ask the user before using a related voice" behaviour is available
  as `VoiceFallback.askFirst`.

## 0.7.0

- **Changed:** the voice settings are no longer opened automatically when a
  voice is missing. The user gets a button: `showMissingVoiceDialog`, or the
  new drop-in `MissingVoicePrompt` widget, opens the right screen when it is
  pressed (the engine's "install voice data" screen on Android, Accessibility
  on macOS, Speech on Windows) and shows the path where no app can open it.
  `openSettingsWhenVoiceMissing = true` restores the automatic behaviour.
- Choosing the related voice in the dialog is remembered
  (`allowRelatedVoice`) and the text is spoken again.
- iOS: `configureAudio(iosSession: IosAudioSession(...))` gives full control
  of the audio session's category, options and mode.
- Android: `configureAudio(navigationGuidance: true)` for turn-by-turn
  prompts.
- `defaultVoice()`, and `SpeechEngineInfo.isDefault` for Android engines.
- Android voices whose data is not downloaded yet are detected:
  `languageStatus()`, `Voice.installed`,
  `voices(includeNotInstalled: true)`, and
  `VoiceUnavailableException.downloadable`.
- `synthesizeToFile` accepts a bare file name and saves it in the app's own
  files folder; `Utterance.filePath` gives the full path.
- macOS: the voice settings link now points at the right pane on current
  versions of macOS.

## 0.6.0

- A language without an installed voice is no longer read by the default
  voice. The utterance fails with `VoiceUnavailableException`; the system's
  voice settings are opened when there is nothing else to offer
  (`openSettingsWhenVoiceMissing`), and `showMissingVoiceDialog` in
  `package:fluent_tts/widgets.dart` lets the user choose. Old behaviour:
  `VoiceFallback.platformDefault`.
- Serbian, Montenegrin, Bosnian and Croatian voices can stand in for each
  other, with Serbian Cyrillic converted to Latin and word offsets kept on the
  original text. Automatic on iOS and macOS; on request elsewhere
  (`VoiceFallback.related`).
- Reading controls: `nextSentence`, `previousSentence`, `seek`, `position`,
  `changeOptions` (new speed or voice from the current word on) and
  `speak(startAt:)`.
- `silence(duration)` queues a pause between utterances.
- `configureAudio(mediaControls: true)`: headset, Bluetooth and system media
  controls pause and continue speech (iOS, macOS, Android).
- Android: `engines()` and `setEngine()`. Every platform:
  `isLanguageAvailable()` and `openVoiceSettings()`.
- `package:fluent_tts/flutter_tts_compat.dart`: a `FlutterTts` class with
  flutter_tts's method names, for switching by changing an import.
- Fixed: seeking or speaking while paused could leave web and Linux stuck in
  the paused state.

## 0.5.0

- Windows: also lists the OneCore voices, reported as `enhanced`.
- Linux: speed now inverts the real mapping of Speech Dispatcher's default
  module, so 2.0 is twice the words per minute. Windows' conversion was
  already SAPI's defined scale and is documented as such.
- Android: for engines that report no word positions, text is spoken a few
  sentences at a time and the pause position is estimated, so a pause repeats
  a sentence or two instead of up to a whole 4000-character chunk.
- Android, iOS, macOS: several Flutter engines take turns instead of cutting
  each other off.
- Web: long texts are spoken in sentence-sized pieces, which avoids desktop
  Chrome cutting off long utterances.
- Added integration tests that run against the real speech engine, a "Measure
  speed" tool in the example, and a CI workflow that builds all six platforms.
- The Windows plugin is now compile-checked against the real Flutter headers.

## 0.4.0

- The queue now lives in Dart. Platforms speak one utterance at a time, which
  removes three native queue implementations and makes queueing behave the
  same everywhere. File rendering takes its turn in the same queue.
- New `TtsPlatform` interface. Apps can test against a fake platform instead
  of mocking channels, and the web implementation no longer imitates a method
  channel.
- **Breaking:** `configureAudio` now merges: it only changes the settings you
  pass. `mixWithOthers` and `duckOthers` are replaced by
  `otherAudio: OtherAudio.duck | mix | interrupt` (default `duck`, the same on
  iOS and Android). The current value is `audioConfig`.
- Fixed: on iOS, other apps' audio stayed paused after speech unless ducking
  was on. The audio session is now released whenever speech ends.
- Fixed: on Android, speech kept talking over phone calls. Audio focus loss
  now pauses speech and it continues when focus returns; the same for iOS
  audio interruptions.
- Fixed: Android only handled audio focus on API 26+; API 24 and 25 now do too.
- Android no longer builds a string for every word callback; iOS no longer
  re-activates the audio session for every utterance; Windows holds COM
  objects in `ComPtr` instead of releasing them by hand.
- The channel protocol is documented in `doc/PROTOCOL.md`, and malformed
  platform events are logged in debug builds instead of vanishing.

## 0.3.0

- `FluentTts` is a true singleton: `FluentTts()` and `FluentTts.instance`
  return the same lazily created object. **Breaking for tests:**
  `FluentTts.forTesting()` is replaced by `FluentTts.resetForTesting()`.
- Android, iOS and macOS use one process-wide speech engine; the plugin class
  is a thin channel adapter. Apps with several Flutter engines share a queue.
- Utterance ids are unique across hot restarts, so a stale native event can no
  longer finish a new utterance.
- The voice list is cached (`voices(refresh: true)` re-reads it) and platform
  voice, speed, pitch and volume are only set when they change.
- `stop()` reports `cancel` for every dropped utterance on Android and Apple
  platforms instead of relying on the platform to do so.

## 0.2.0

- Added web (Web Speech API), Windows (SAPI) and Linux (Speech Dispatcher).
- Speech is now audible in silent mode by default on iOS and Android.
- **Breaking:** `configureAudioSession` is replaced by `configureAudio`, which
  adds `respectSilentMode`, `duckOthers`, `manageAudioSession` and
  `showVolumePanelWhenMuted`. Audio ducking is released when the queue drains.
- Speech always uses the media volume. When it is at zero, the utterance
  reports `SpeechMuted` and Android shows the system volume slider.
  `outputVolume()` reads the current level.

## 0.1.0

- Initial release: speak, queue, pause/resume, stop, voices, word events,
  synthesis to file. iOS and macOS via Swift Package Manager, Android.
