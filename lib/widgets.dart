/// Ready-made widgets: one to wrap the app in so that speech needs no other
/// setup, and the dialog shown when a language has no installed voice.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'fluent_tts.dart';
import 'src/missing_voice_texts.dart';

export 'src/missing_voice_texts.dart';

/// What the user chose in [showMissingVoiceDialog].
enum MissingVoiceChoice {
  /// Install the voice. Where the platform allows it, the system's voice
  /// settings have been opened.
  install,

  /// Read the text with a voice of a related language instead.
  useRelated,

  /// Do nothing.
  cancel,
}

/// Wrap the app in this once and speech needs no other setup:
///
/// ```dart
/// MaterialApp(home: FluentTtsScope(child: HomePage()));
///
/// // anywhere in the app
/// FluentTts().speak('Dobar dan');
/// ```
///
/// It does two things:
///
/// * It tells [FluentTts] which language the app is in (`FluentTts.language`)
///   and keeps that up to date, so every `speak` gets a voice for that
///   language, or an installed voice of a related one.
/// * When an utterance fails because no such voice is installed, it shows
///   [showMissingVoiceDialog], in the app's language, with a button that
///   takes the user to where voices are installed.
///
/// It must be below `MaterialApp` (or any `Navigator` and `Localizations`).
///
/// The dialog is built with `package:material_ui`, so the `MaterialApp`
/// above it has to come from `package:material_ui/material_ui.dart`, not
/// from the deprecated `package:flutter/material.dart`.
class FluentTtsScope extends StatefulWidget {
  const FluentTtsScope({
    super.key,
    required this.child,
    this.language,
    this.promptForMissingVoice = true,
    this.texts,
    this.onChoice,
  });

  final Widget child;

  /// The language to speak, as a tag such as `sr` or `hr-HR`. Defaults to
  /// the language the app is displayed in.
  final String? language;

  /// Whether to show the dialog when a voice is missing. Turn it off to
  /// handle `VoiceUnavailableException` yourself.
  final bool promptForMissingVoice;

  /// The dialog's words. Defaults to the built-in ones for the app's
  /// language (see [MissingVoiceTexts.forLocale]).
  final MissingVoiceTexts? texts;

  /// Told what the user chose in the dialog.
  final void Function(
    VoiceUnavailableException error,
    MissingVoiceChoice choice,
  )?
  onChoice;

  @override
  State<FluentTtsScope> createState() => _FluentTtsScopeState();
}

class _FluentTtsScopeState extends State<FluentTtsScope> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncLanguage();
  }

  @override
  void didUpdateWidget(FluentTtsScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncLanguage();
  }

  void _syncLanguage() {
    final language =
        widget.language ??
        Localizations.maybeLocaleOf(context)?.toLanguageTag();
    if (language != null) FluentTts().language = language;
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.promptForMissingVoice) return widget.child;
    return MissingVoicePrompt(
      texts: widget.texts,
      onChoice: widget.onChoice,
      child: widget.child,
    );
  }
}

/// Tells the user that no voice for [error]'s language is installed and
/// lets them choose what to do about it.
///
/// The dialog always says where voices are installed on this device. Its
/// main button takes the user straight there on the platforms that allow it
/// (the speech engine's voice download screen on Android, Accessibility
/// settings on macOS, Speech settings on Windows); nothing is opened until
/// they press it.
///
/// Related voices (Croatian for Serbian, for example) are normally used
/// without asking, so this dialog is only about installing. With
/// [VoiceFallback.askFirst] it has a second button that uses the related
/// voice: the choice is remembered with `FluentTts.allowRelatedVoice` and,
/// unless [speakAgain] is false, the text that failed is spoken again.
///
/// ```dart
/// try {
///   await tts.speak(text, options: options).done;
/// } on VoiceUnavailableException catch (error) {
///   await showMissingVoiceDialog(context, error);
/// }
/// ```
///
/// The words come from [texts], which defaults to the built-in ones for the
/// app's language: Serbian, Croatian, Bosnian, Montenegrin, or English.
Future<MissingVoiceChoice> showMissingVoiceDialog(
  BuildContext context,
  VoiceUnavailableException error, {
  MissingVoiceTexts? texts,
  bool speakAgain = true,
}) async {
  final tts = FluentTts();
  final words =
      texts ??
      MissingVoiceTexts.forLocale(Localizations.maybeLocaleOf(context));
  final canOpen = tts.canOpenVoiceSettings;
  final related = error.relatedVoices.isEmpty
      ? null
      : error.relatedVoices.first;

  final language = words.languageLabel(error.language);
  var message = (error.downloadable ? words.notDownloaded : words.noVoice)
      .replaceAll('{language}', language);
  if (related != null) {
    final canRead = words.relatedCanRead
        .replaceAll('{name}', related.name)
        .replaceAll('{locale}', related.locale);
    message = '$message $canRead';
  }

  final choice =
      await showDialog<MissingVoiceChoice>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(words.title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(message),
              const SizedBox(height: 12),
              Text(
                '${words.howToInstall}${words.installHint}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () =>
                  Navigator.of(context).pop(MissingVoiceChoice.cancel),
              child: Text(words.cancel),
            ),
            if (related != null)
              TextButton(
                onPressed: () =>
                    Navigator.of(context).pop(MissingVoiceChoice.useRelated),
                child: Text(words.useVoice.replaceAll('{name}', related.name)),
              ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(context).pop(MissingVoiceChoice.install),
              child: Text(canOpen ? words.openSettings : words.ok),
            ),
          ],
        ),
      ) ??
      MissingVoiceChoice.cancel;

  switch (choice) {
    case MissingVoiceChoice.install:
      if (canOpen) await tts.openVoiceSettings();
    case MissingVoiceChoice.useRelated:
      tts.allowRelatedVoice(error.language);
      final text = error.text;
      if (speakAgain && text != null) {
        tts.speak(text, options: error.options ?? const SpeechOptions());
      }
    case MissingVoiceChoice.cancel:
      break;
  }
  return choice;
}

/// Shows [showMissingVoiceDialog] by itself whenever any utterance fails
/// because its language has no voice. [FluentTtsScope] includes it; use this
/// on its own only if you set `FluentTts.language` yourself.
///
/// A language the user dismissed is not asked about again until the app
/// restarts.
class MissingVoicePrompt extends StatefulWidget {
  const MissingVoicePrompt({
    super.key,
    required this.child,
    this.texts,
    this.onChoice,
  });

  final Widget child;

  /// The dialog's words; see [showMissingVoiceDialog].
  final MissingVoiceTexts? texts;

  /// Told what the user chose, for apps that want to remember it.
  final void Function(
    VoiceUnavailableException error,
    MissingVoiceChoice choice,
  )?
  onChoice;

  @override
  State<MissingVoicePrompt> createState() => _MissingVoicePromptState();
}

class _MissingVoicePromptState extends State<MissingVoicePrompt> {
  StreamSubscription<SpeechEvent>? _subscription;
  final Set<String> _dismissed = <String>{};
  bool _showing = false;

  @override
  void initState() {
    super.initState();
    _subscription = FluentTts().events.listen(_onEvent);
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  Future<void> _onEvent(SpeechEvent event) async {
    if (event is! SpeechFailed) return;
    final error = event.error;
    if (error is! VoiceUnavailableException) return;
    if (_showing || !mounted || _dismissed.contains(error.language)) return;

    _showing = true;
    final choice = await showMissingVoiceDialog(
      context,
      error,
      texts: widget.texts,
    );
    _showing = false;
    if (choice == MissingVoiceChoice.cancel) _dismissed.add(error.language);
    widget.onChoice?.call(error, choice);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
