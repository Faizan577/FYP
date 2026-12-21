import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class AppLocalizations {
  const AppLocalizations(this.locale, this._strings);

  final Locale locale;
  final Map<String, dynamic> _strings;

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  static AppLocalizations of(BuildContext context) {
    final localizations =
        Localizations.of<AppLocalizations>(context, AppLocalizations);
    assert(localizations != null, 'AppLocalizations is not available.');
    return localizations!;
  }

  String translate(String source) => _strings[source] as String? ?? source;

  String translateDiseaseLabel(String source) {
    if (locale.languageCode != 'ur') return source;

    final parts = source.split('___');
    final disease = parts.last.replaceAll('_', ' ').trim();
    final normalized = disease.toLowerCase();
    for (final entry in _strings.entries) {
      if (entry.key.toLowerCase() == normalized) {
        final translated = entry.value as String;
        return parts.length == 1 ? translated : '${parts.first} — $translated';
      }
    }
    return source;
  }
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) =>
      const {'en', 'ur'}.contains(locale.languageCode);

  @override
  Future<AppLocalizations> load(Locale locale) async {
    final languageCode = locale.languageCode == 'ur' ? 'ur' : 'en';
    final json = await rootBundle.loadString('lib/l10n/app_$languageCode.arb');
    final strings = jsonDecode(json) as Map<String, dynamic>;
    return SynchronousFuture(AppLocalizations(locale, strings));
  }

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

extension AppLocalizationsBuildContext on BuildContext {
  String tr(String source) =>
      Localizations.of<AppLocalizations>(this, AppLocalizations)
          ?.translate(source) ??
      source;

  String diseaseLabel(String source) =>
      Localizations.of<AppLocalizations>(this, AppLocalizations)
          ?.translateDiseaseLabel(source) ??
      source;
}
