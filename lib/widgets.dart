/// Ready-made widgets: one to wrap the app in so that speech needs no other
/// setup, and the dialog shown when a language has no installed voice.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';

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
/// It must be below the app widget (`MaterialApp`, `CupertinoApp` or
/// `WidgetsApp`: anything that provides a `Navigator` and `Localizations`).
///
/// The dialog is drawn with Flutter's basic widgets, so it works in every
/// app whatever design library it uses, and follows the device's light or
/// dark mode. To show the app's own kind of dialog instead, pass
/// [dialogBuilder].
class FluentTtsScope extends StatefulWidget {
  const FluentTtsScope({
    super.key,
    required this.child,
    this.language,
    this.promptForMissingVoice = true,
    this.texts,
    this.dialogBuilder,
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

  /// Builds the dialog in the app's own style; see [showMissingVoiceDialog].
  final MissingVoiceDialogBuilder? dialogBuilder;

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
      dialogBuilder: widget.dialogBuilder,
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
///
/// The dialog is drawn with Flutter's basic widgets, so it needs nothing
/// from the app but a `Navigator`, and it follows the device's light or
/// dark mode. To show a dialog in the app's own style, pass [builder]: it
/// gets the finished words and returns the dialog, whose buttons close it
/// with `Navigator.of(context).pop(choice)`:
///
/// ```dart
/// showMissingVoiceDialog(
///   context,
///   error,
///   builder: (context, content) => AlertDialog(
///     title: Text(content.title),
///     content: Text('${content.message}\n\n${content.hint}'),
///     actions: [
///       TextButton(
///         onPressed: () =>
///             Navigator.of(context).pop(MissingVoiceChoice.cancel),
///         child: Text(content.cancelLabel),
///       ),
///       FilledButton(
///         onPressed: () =>
///             Navigator.of(context).pop(MissingVoiceChoice.install),
///         child: Text(content.installLabel),
///       ),
///     ],
///   ),
/// );
/// ```
Future<MissingVoiceChoice> showMissingVoiceDialog(
  BuildContext context,
  VoiceUnavailableException error, {
  MissingVoiceTexts? texts,
  MissingVoiceDialogBuilder? builder,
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

  final content = MissingVoiceDialogContent(
    title: words.title,
    message: message,
    hint: '${words.howToInstall}${words.installHint}',
    cancelLabel: words.cancel,
    relatedLabel: related == null
        ? null
        : words.useVoice.replaceAll('{name}', related.name),
    installLabel: canOpen ? words.openSettings : words.ok,
  );

  final choice =
      await showGeneralDialog<MissingVoiceChoice>(
        context: context,
        barrierDismissible: true,
        barrierLabel: words.cancel,
        pageBuilder: (context, _, _) =>
            builder?.call(context, content) ?? _VoiceDialog(content),
      ) ??
      MissingVoiceChoice.cancel;

  switch (choice) {
    case MissingVoiceChoice.install:
      if (canOpen) await tts.openVoiceSettings();
    case MissingVoiceChoice.useRelated:
      tts.allowRelatedVoice(error.language);
      final text = error.text;
      if (speakAgain && text != null) {
        tts.speak(text, options: error.options);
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
    this.dialogBuilder,
    this.onChoice,
  });

  final Widget child;

  /// The dialog's words; see [showMissingVoiceDialog].
  final MissingVoiceTexts? texts;

  /// Builds the dialog in the app's own style; see [showMissingVoiceDialog].
  final MissingVoiceDialogBuilder? dialogBuilder;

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
      builder: widget.dialogBuilder,
    );
    _showing = false;
    if (choice == MissingVoiceChoice.cancel) _dismissed.add(error.language);
    widget.onChoice?.call(error, choice);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Builds the missing-voice dialog in the app's own style. Its buttons close
/// it with `Navigator.of(context).pop(choice)`, where `choice` is a
/// [MissingVoiceChoice]; see [showMissingVoiceDialog] for an example.
typedef MissingVoiceDialogBuilder =
    Widget Function(BuildContext context, MissingVoiceDialogContent content);

/// The finished words of the missing-voice dialog, for a
/// [MissingVoiceDialogBuilder].
@immutable
class MissingVoiceDialogContent {
  const MissingVoiceDialogContent({
    required this.title,
    required this.message,
    required this.hint,
    required this.cancelLabel,
    required this.installLabel,
    this.relatedLabel,
  });

  final String title;

  /// Which language has no voice, and which related voice could read it.
  final String message;

  /// Where voices are installed on this device.
  final String hint;

  /// Label of the button for [MissingVoiceChoice.cancel].
  final String cancelLabel;

  /// Label of the button for [MissingVoiceChoice.install]: "Open voice
  /// settings" where the app can open them, otherwise "OK".
  final String installLabel;

  /// Label of the button for [MissingVoiceChoice.useRelated], or null when
  /// there is no related voice to offer.
  final String? relatedLabel;
}

/// The colours of the built-in dialog, for light and dark mode.
class _DialogColors {
  const _DialogColors({
    required this.surface,
    required this.text,
    required this.muted,
    required this.accent,
    required this.onAccent,
    required this.highlight,
  });

  static const _DialogColors light = _DialogColors(
    surface: Color(0xFFFFFFFF),
    text: Color(0xFF1C1B1F),
    muted: Color(0xFF5F5F66),
    accent: Color(0xFF1C1B1F),
    onAccent: Color(0xFFFFFFFF),
    highlight: Color(0x1F000000),
  );

  static const _DialogColors dark = _DialogColors(
    surface: Color(0xFF2B2B30),
    text: Color(0xFFECECF0),
    muted: Color(0xFFB4B4BC),
    accent: Color(0xFFECECF0),
    onAccent: Color(0xFF1C1B1F),
    highlight: Color(0x29FFFFFF),
  );

  final Color surface;
  final Color text;
  final Color muted;
  final Color accent;
  final Color onAccent;
  final Color highlight;
}

/// The built-in dialog: a card with a title, the message and its buttons,
/// made of basic widgets only so that it works in any app.
class _VoiceDialog extends StatelessWidget {
  const _VoiceDialog(this.content);

  final MissingVoiceDialogContent content;

  @override
  Widget build(BuildContext context) {
    final dark =
        MediaQuery.maybePlatformBrightnessOf(context)?.name == 'dark';
    final colors = dark ? _DialogColors.dark : _DialogColors.light;
    final related = content.relatedLabel;

    void close(MissingVoiceChoice choice) => Navigator.of(context).pop(choice);

    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Semantics(
              scopesRoute: true,
              namesRoute: true,
              explicitChildNodes: true,
              label: content.title,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x40000000),
                      blurRadius: 24,
                      offset: Offset(0, 8),
                    ),
                  ],
                ),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  // Outside a Material app's page there is no text style to
                  // inherit, so the dialog brings its own.
                  child: DefaultTextStyle(
                    style: TextStyle(
                      color: colors.text,
                      fontSize: 15,
                      height: 1.4,
                      fontWeight: FontWeight.w400,
                      decoration: TextDecoration.none,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          content.title,
                          style: const TextStyle(
                            fontSize: 20,
                            height: 1.3,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Flexible(
                          child: SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(content.message),
                                const SizedBox(height: 12),
                                Text(
                                  content.hint,
                                  style: TextStyle(
                                    color: colors.muted,
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 24),
                        SizedBox(
                          width: double.infinity,
                          child: Wrap(
                            alignment: WrapAlignment.end,
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              _DialogButton(
                                label: content.cancelLabel,
                                colors: colors,
                                onPressed: () =>
                                    close(MissingVoiceChoice.cancel),
                              ),
                              if (related != null)
                                _DialogButton(
                                  label: related,
                                  colors: colors,
                                  onPressed: () =>
                                      close(MissingVoiceChoice.useRelated),
                                ),
                              _DialogButton(
                                label: content.installLabel,
                                colors: colors,
                                filled: true,
                                autofocus: true,
                                onPressed: () =>
                                    close(MissingVoiceChoice.install),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A button of the built-in dialog. It can be tapped, clicked, and reached
/// and pressed from the keyboard, and screen readers announce it as a button.
class _DialogButton extends StatefulWidget {
  const _DialogButton({
    required this.label,
    required this.colors,
    required this.onPressed,
    this.filled = false,
    this.autofocus = false,
  });

  final String label;
  final _DialogColors colors;
  final VoidCallback onPressed;

  /// Whether this is the dialog's main button.
  final bool filled;
  final bool autofocus;

  @override
  State<_DialogButton> createState() => _DialogButtonState();
}

class _DialogButtonState extends State<_DialogButton> {
  bool _hovered = false;
  bool _focused = false;
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed != value) setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final colors = widget.colors;
    final highlighted = _hovered || _focused || _pressed;
    final press = CallbackAction<Intent>(
      onInvoke: (_) {
        widget.onPressed();
        return null;
      },
    );

    return FocusableActionDetector(
      autofocus: widget.autofocus,
      mouseCursor: SystemMouseCursors.click,
      onShowHoverHighlight: (value) => setState(() => _hovered = value),
      onShowFocusHighlight: (value) => setState(() => _focused = value),
      actions: <Type, Action<Intent>>{
        ActivateIntent: press,
        ButtonActivateIntent: press,
      },
      child: Semantics(
        button: true,
        container: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          onTapDown: (_) => _setPressed(true),
          onTapUp: (_) => _setPressed(false),
          onTapCancel: () => _setPressed(false),
          child: Container(
            constraints: const BoxConstraints(minWidth: 64, minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            // A filled button dims a little when highlighted; a plain one
            // gets a faint background.
            foregroundDecoration: widget.filled && highlighted
                ? BoxDecoration(
                    color: colors.highlight,
                    borderRadius: BorderRadius.circular(22),
                  )
                : null,
            decoration: BoxDecoration(
              color: widget.filled
                  ? colors.accent
                  : (highlighted ? colors.highlight : null),
              borderRadius: BorderRadius.circular(22),
              border: _focused
                  ? Border.all(color: colors.text, width: 2)
                  : Border.all(color: const Color(0x00000000), width: 2),
            ),
            // Shrink-wrapped, so that buttons sit side by side.
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Text(
                widget.label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: widget.filled ? colors.onAccent : colors.text,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
