import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart';

import 'transliteration.dart';

/// The words of the "voice not installed" dialog, in one language.
///
/// Built in: English, Serbian (Cyrillic and Latin), Croatian, Bosnian and
/// Montenegrin; [forLocale] picks one. For any other language, make your own
/// with the constructor or [copyWith] and pass it to the dialog.
///
/// `{language}`, `{name}`, `{locale}` and `{tag}` in the texts are replaced
/// when the dialog is shown.
@immutable
class MissingVoiceTexts {
  const MissingVoiceTexts({
    required this.title,
    required this.noVoice,
    required this.notDownloaded,
    required this.relatedCanRead,
    required this.howToInstall,
    required this.openSettings,
    required this.ok,
    required this.cancel,
    required this.useVoice,
    required this.namedLanguage,
    required this.otherLanguage,
    required this.languageNames,
    required this.installHints,
  });

  /// Dialog title.
  final String title;

  /// "No voice is installed for {language}."
  final String noVoice;

  /// "The voice for {language} has not been downloaded yet."
  final String notDownloaded;

  /// "{name} ({locale}) can read it instead."
  final String relatedCanRead;

  /// Introduces the install hint: "To install one: ".
  final String howToInstall;

  /// The button that opens the system's voice settings.
  final String openSettings;

  /// The button shown instead where no app can open those settings.
  final String ok;
  final String cancel;

  /// "Use {name}".
  final String useVoice;

  /// How a language with a known name is referred to: "{name}".
  final String namedLanguage;

  /// How any other language is referred to: "{tag}".
  final String otherLanguage;

  /// Names of languages by code (`sr`, `hr`, ...), in this language.
  final Map<String, String> languageNames;

  /// Where voices are installed, by platform: `ios`, `macos`, `android`,
  /// `windows`, `linux` and `web`.
  final Map<String, String> installHints;

  /// How to refer to the language with this tag: its name where known,
  /// otherwise the tag itself.
  String languageLabel(String tag) {
    final base = tag.split(RegExp('[-_]')).first.toLowerCase();
    final name = languageNames[base];
    return name == null
        ? otherLanguage.replaceAll('{tag}', tag)
        : namedLanguage.replaceAll('{name}', name);
  }

  /// Where voices are installed on the platform the app is running on.
  String get installHint {
    final String key;
    if (kIsWeb) {
      key = 'web';
    } else {
      key = switch (defaultTargetPlatform) {
        TargetPlatform.iOS => 'ios',
        TargetPlatform.macOS => 'macos',
        TargetPlatform.android => 'android',
        TargetPlatform.windows => 'windows',
        TargetPlatform.linux || TargetPlatform.fuchsia => 'linux',
      };
    }
    return installHints[key] ?? '';
  }

  /// The built-in texts that fit [locale]; English for everything else.
  static MissingVoiceTexts forLocale(Locale? locale) {
    if (locale == null) return english;
    final code = locale.languageCode.toLowerCase();
    if (code == 'cnr' || (code == 'sr' && locale.countryCode == 'ME')) {
      return montenegrin;
    }
    return switch (code) {
      // Plain "sr" means Cyrillic, as it does on Android and Apple systems.
      'sr' => locale.scriptCode == 'Latn' ? serbianLatin : serbianCyrillic,
      'sh' => serbianLatin,
      'hr' => croatian,
      'bs' => bosnian,
      _ => english,
    };
  }

  MissingVoiceTexts copyWith({
    String? title,
    String? noVoice,
    String? notDownloaded,
    String? relatedCanRead,
    String? howToInstall,
    String? openSettings,
    String? ok,
    String? cancel,
    String? useVoice,
    String? namedLanguage,
    String? otherLanguage,
    Map<String, String>? languageNames,
    Map<String, String>? installHints,
  }) {
    return MissingVoiceTexts(
      title: title ?? this.title,
      noVoice: noVoice ?? this.noVoice,
      notDownloaded: notDownloaded ?? this.notDownloaded,
      relatedCanRead: relatedCanRead ?? this.relatedCanRead,
      howToInstall: howToInstall ?? this.howToInstall,
      openSettings: openSettings ?? this.openSettings,
      ok: ok ?? this.ok,
      cancel: cancel ?? this.cancel,
      useVoice: useVoice ?? this.useVoice,
      namedLanguage: namedLanguage ?? this.namedLanguage,
      otherLanguage: otherLanguage ?? this.otherLanguage,
      languageNames: languageNames ?? this.languageNames,
      installHints: installHints ?? this.installHints,
    );
  }

  /// The same texts with Serbian Cyrillic written in Latin script.
  MissingVoiceTexts _inLatin() {
    String latin(String text) => serbianCyrillicToLatin(text).text;
    Map<String, String> each(Map<String, String> map) => {
      for (final entry in map.entries) entry.key: latin(entry.value),
    };
    return MissingVoiceTexts(
      title: latin(title),
      noVoice: latin(noVoice),
      notDownloaded: latin(notDownloaded),
      relatedCanRead: latin(relatedCanRead),
      howToInstall: latin(howToInstall),
      openSettings: latin(openSettings),
      ok: latin(ok),
      cancel: latin(cancel),
      useVoice: latin(useVoice),
      namedLanguage: latin(namedLanguage),
      otherLanguage: latin(otherLanguage),
      languageNames: each(languageNames),
      installHints: each(installHints),
    );
  }

  static const MissingVoiceTexts english = MissingVoiceTexts(
    title: 'Voice not installed',
    noVoice: 'This device has no voice installed for {language}.',
    notDownloaded:
        'The voice for {language} has not been downloaded to this device yet.',
    relatedCanRead: '{name} ({locale}) can read it instead.',
    howToInstall: 'To install one: ',
    openSettings: 'Open voice settings',
    ok: 'OK',
    cancel: 'Cancel',
    useVoice: 'Use {name}',
    namedLanguage: '{name}',
    otherLanguage: '{tag}',
    languageNames: {
      'sr': 'Serbian',
      'hr': 'Croatian',
      'bs': 'Bosnian',
      'cnr': 'Montenegrin',
      'en': 'English',
    },
    installHints: {
      'ios':
          'Settings → Accessibility → Read & Speak (Spoken Content on older '
          'versions) → Voices',
      'macos':
          'System Settings → Accessibility → Read & Speak (Spoken Content on '
          'older versions) → System voice → Manage Voices',
      'android':
          'Settings → System → Languages → Text-to-speech output → settings '
          'of the preferred engine → Install voice data',
      'windows':
          'Settings → Time & language → Speech → Manage voices → Add voices',
      'linux':
          'Install a Speech Dispatcher voice for the language, for example '
          'the espeak-ng package.',
      'web':
          'Voices come from the browser and the operating system. Install '
          'the language in the system\'s speech settings, then restart the '
          'browser.',
    },
  );

  /// Serbian in Cyrillic. [serbianLatin] is derived from it, so the two
  /// always say the same thing.
  static const MissingVoiceTexts serbianCyrillic = MissingVoiceTexts(
    title: 'Глас није инсталиран',
    noVoice: 'На овом уређају није инсталиран глас за {language}.',
    notDownloaded: 'Глас за {language} још није преузет на овај уређај.',
    relatedCanRead: 'Уместо њега текст може да чита {name} ({locale}).',
    howToInstall: 'Како да инсталирате глас: ',
    openSettings: 'Отвори подешавања гласа',
    ok: 'У реду',
    cancel: 'Откажи',
    useVoice: 'Користи глас {name}',
    namedLanguage: '{name} језик',
    otherLanguage: 'језик „{tag}“',
    languageNames: {
      'sr': 'српски',
      'hr': 'хрватски',
      'bs': 'босански',
      'cnr': 'црногорски',
      'en': 'енглески',
    },
    installHints: {
      'ios':
          'У апликацији Settings (Подешавања) отворите Accessibility '
          '(Приступачност), затим Read & Speak (раније Spoken Content), па '
          'Voices.',
      'macos':
          'У System Settings (Системска подешавања) отворите Accessibility '
          '(Приступачност), затим Read & Speak (раније Spoken Content), па '
          'System voice → Manage Voices.',
      'android':
          'Подешавања → Систем → Језици → Претварање текста у говор → '
          'подешавања изабраног механизма → Инсталирање гласовних података.',
      'windows':
          'Подешавања → Време и језик → Говор → Управљање гласовима → Додај '
          'гласове.',
      'linux':
          'Инсталирајте глас за Speech Dispatcher за овај језик, на пример '
          'пакет espeak-ng.',
      'web':
          'Гласови долазе из прегледача и оперативног система. Инсталирајте '
          'језик у подешавањима говора у систему, па поново покрените '
          'прегледач.',
    },
  );

  /// Serbian in Latin script.
  static final MissingVoiceTexts serbianLatin = serbianCyrillic._inLatin();

  static const MissingVoiceTexts croatian = MissingVoiceTexts(
    title: 'Glas nije instaliran',
    noVoice: 'Na ovom uređaju nije instaliran glas za {language}.',
    notDownloaded: 'Glas za {language} još nije preuzet na ovaj uređaj.',
    relatedCanRead: 'Umjesto njega tekst može čitati {name} ({locale}).',
    howToInstall: 'Kako instalirati glas: ',
    openSettings: 'Otvori postavke glasa',
    ok: 'U redu',
    cancel: 'Odustani',
    useVoice: 'Koristi glas {name}',
    namedLanguage: '{name} jezik',
    otherLanguage: 'jezik „{tag}“',
    languageNames: {
      'sr': 'srpski',
      'hr': 'hrvatski',
      'bs': 'bosanski',
      'cnr': 'crnogorski',
      'en': 'engleski',
    },
    installHints: {
      'ios':
          'U aplikaciji Settings (Postavke) otvorite Accessibility '
          '(Pristupačnost), zatim Read & Speak (ranije Spoken Content), pa '
          'Voices.',
      'macos':
          'U System Settings (Postavke sustava) otvorite Accessibility '
          '(Pristupačnost), zatim Read & Speak (ranije Spoken Content), pa '
          'System voice → Manage Voices.',
      'android':
          'Postavke → Sustav → Jezici → Pretvaranje teksta u govor → postavke '
          'odabranog alata → Instaliranje glasovnih podataka.',
      'windows':
          'Postavke → Vrijeme i jezik → Govor → Upravljanje glasovima → Dodaj '
          'glasove.',
      'linux':
          'Instalirajte glas za Speech Dispatcher za ovaj jezik, na primjer '
          'paket espeak-ng.',
      'web':
          'Glasovi dolaze iz preglednika i operacijskog sustava. Instalirajte '
          'jezik u postavkama govora u sustavu, pa ponovno pokrenite '
          'preglednik.',
    },
  );

  static const MissingVoiceTexts bosnian = MissingVoiceTexts(
    title: 'Glas nije instaliran',
    noVoice: 'Na ovom uređaju nije instaliran glas za {language}.',
    notDownloaded: 'Glas za {language} još nije preuzet na ovaj uređaj.',
    relatedCanRead: 'Umjesto njega tekst može čitati {name} ({locale}).',
    howToInstall: 'Kako instalirati glas: ',
    openSettings: 'Otvori postavke glasa',
    ok: 'U redu',
    cancel: 'Otkaži',
    useVoice: 'Koristi glas {name}',
    namedLanguage: '{name} jezik',
    otherLanguage: 'jezik „{tag}“',
    languageNames: {
      'sr': 'srpski',
      'hr': 'hrvatski',
      'bs': 'bosanski',
      'cnr': 'crnogorski',
      'en': 'engleski',
    },
    installHints: {
      'ios':
          'U aplikaciji Settings (Postavke) otvorite Accessibility '
          '(Pristupačnost), zatim Read & Speak (ranije Spoken Content), pa '
          'Voices.',
      'macos':
          'U System Settings (Postavke sistema) otvorite Accessibility '
          '(Pristupačnost), zatim Read & Speak (ranije Spoken Content), pa '
          'System voice → Manage Voices.',
      'android':
          'Postavke → Sistem → Jezici → Pretvaranje teksta u govor → postavke '
          'odabranog alata → Instaliranje glasovnih podataka.',
      'windows':
          'Postavke → Vrijeme i jezik → Govor → Upravljanje glasovima → Dodaj '
          'glasove.',
      'linux':
          'Instalirajte glas za Speech Dispatcher za ovaj jezik, na primjer '
          'paket espeak-ng.',
      'web':
          'Glasovi dolaze iz pretraživača i operativnog sistema. Instalirajte '
          'jezik u postavkama govora u sistemu, pa ponovo pokrenite '
          'pretraživač.',
    },
  );

  static const MissingVoiceTexts montenegrin = MissingVoiceTexts(
    title: 'Glas nije instaliran',
    noVoice: 'Na ovom uređaju nije instaliran glas za {language}.',
    notDownloaded: 'Glas za {language} još nije preuzet na ovaj uređaj.',
    relatedCanRead: 'Umjesto njega tekst može da čita {name} ({locale}).',
    howToInstall: 'Kako da instalirate glas: ',
    openSettings: 'Otvori podešavanja glasa',
    ok: 'U redu',
    cancel: 'Otkaži',
    useVoice: 'Koristi glas {name}',
    namedLanguage: '{name} jezik',
    otherLanguage: 'jezik „{tag}“',
    languageNames: {
      'sr': 'srpski',
      'hr': 'hrvatski',
      'bs': 'bosanski',
      'cnr': 'crnogorski',
      'en': 'engleski',
    },
    installHints: {
      'ios':
          'U aplikaciji Settings (Podešavanja) otvorite Accessibility '
          '(Pristupačnost), zatim Read & Speak (ranije Spoken Content), pa '
          'Voices.',
      'macos':
          'U System Settings (Sistemska podešavanja) otvorite Accessibility '
          '(Pristupačnost), zatim Read & Speak (ranije Spoken Content), pa '
          'System voice → Manage Voices.',
      'android':
          'Podešavanja → Sistem → Jezici → Pretvaranje teksta u govor → '
          'podešavanja izabranog mehanizma → Instaliranje glasovnih podataka.',
      'windows':
          'Podešavanja → Vrijeme i jezik → Govor → Upravljanje glasovima → '
          'Dodaj glasove.',
      'linux':
          'Instalirajte glas za Speech Dispatcher za ovaj jezik, na primjer '
          'paket espeak-ng.',
      'web':
          'Glasovi dolaze iz pregledača i operativnog sistema. Instalirajte '
          'jezik u podešavanjima govora u sistemu, pa ponovo pokrenite '
          'pregledač.',
    },
  );
}
