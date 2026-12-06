# Platform protocol

`MethodChannelTts` (Dart) and the native implementations (Android, iOS/macOS,
Windows, Linux) talk over two channels. This file is the single description
of that contract; the web implementation does not use it, because it
implements `TtsPlatform` directly in Dart.

A platform handles **one utterance at a time** and keeps no queue. Queueing
lives in Dart, in `FluentTts`.

## Method channel `fluent_tts/methods`

| Method | Arguments | Returns | Behaviour |
|---|---|---|---|
| `speak` | request map | null | Start speaking now. Whatever the caller had in progress is stopped first and reports `cancel`. |
| `synthesizeToFile` | request map + `path` | null | Same, but render to the file. Error `unsupported` where not available. |
| `stop` | none | null | Stop what the caller has in progress or waiting; it reports `cancel`. |
| `pause` | none | bool | False if nothing could be paused. |
| `resume` | none | bool | False if nothing was paused. |
| `getVoices` | `refresh`: bool | list of voice maps | `refresh` bypasses native caches. |
| `getOutputVolume` | none | double 0..1 or null | Null where it cannot be read. |
| `configureAudio` | audio map | null | Ignored where the concept does not exist. |
| `openVoiceSettings` | none | bool | Open the system screen where voices are installed. Optional: "not implemented" counts as false. |
| `getEngines` | none | list of `{id, name, isDefault}` | Android only. Optional. |
| `setEngine` | `id` | bool | Android only. Optional. Cancels what is in progress. |
| `getDefaultVoice` | `language` (string or null) | voice id or null | The voice the system would pick. Optional. |
| `getOutputDirectory` | none | path or null | Folder for files given only a name. Optional. |

The `id` in a request is not the Dart utterance's id but
`<utterance id>#<segment>`: seeking or changing options mid-utterance sends
the rest of the text as a new segment, and the segment number lets Dart drop
late events of the previous one. Platforms treat the id as opaque. Likewise
`text` is whatever is left to speak, possibly converted to another script;
Dart maps word offsets back to the original text.

Request map: `id` (string), `text` (string), `voiceId` (string or null),
`language` (BCP-47 string or null), `rate` (double, 1.0 = normal, 0.1 to 3.0),
`pitch` (double, 0.5 to 2.0), `volume` (double, 0.0 to 1.0).

Voice map: `id`, `name`, `locale` (BCP-47), `quality` (`standard`,
`enhanced`, `premium`), `gender` (`male`, `female`, `unspecified`),
`requiresNetwork` (bool), `installed` (bool, default true; false for a voice
whose data still has to be downloaded).

Audio map: `respectSilentMode` (bool), `otherAudio` (`duck`, `mix`,
`interrupt`), `manageAudioSession` (bool), `showVolumePanelWhenMuted` (bool),
`mediaControls` (bool), `mediaTitle` (string or null), `navigationGuidance`
(bool, Android), `iosSession` (null, or a map with `category`, `options`
(list) and `mode`, all as the names of the Dart enums). `backgroundPlayback`
(bool): if the app has not declared what the platform needs for it, the call
fails with the error code `background_not_set_up` and a message saying what
to add.
Dart sends it once before the first utterance, so Dart's defaults are the
only defaults that matter.

Errors use these codes: `bad_arguments`, `engine_unavailable`, `unsupported`,
`background_not_set_up`.

## Event channel `fluent_tts/events`

Every event is a map with `type` and `id` (the utterance id).

| `type` | Extra keys | Meaning |
|---|---|---|
| `start` | | Audio started. Sent once per utterance. |
| `progress` | `start`, `end` | A word is about to be spoken. UTF-16 offsets into the request's `text`. |
| `muted` | | Output volume is zero. Sent before `start`. |
| `pause` | | Paused, by the app or by the system (phone call). |
| `resume` | | Continued. |
| `done` | | Finished normally. Terminal. |
| `cancel` | | Stopped or replaced. Terminal. |
| `error` | `message` | Failed. Terminal. |

Dart ignores events whose `id` is not the utterance it is waiting on, so a
platform may report late on something that was already stopped.

## Several Flutter engines

Android and iOS/macOS have one native engine per process, shared by every
Flutter engine. "The caller" above is the Flutter engine that made the call:
`speak` and `stop` only replace or stop that engine's own utterance. If
another Flutter engine's utterance is in progress, a `speak` waits for it to
end (one waiting request per Flutter engine) and then starts.
