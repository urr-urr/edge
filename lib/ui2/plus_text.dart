// Strings for the features this fork adds (check-in on Today, sync schedule,
// wake guard, bedtime tile, night timeline, database restore).
//
// They live here instead of in the .arb files on purpose: the fork only ships
// English and German, and keeping its own copy in one file means an upstream
// merge never conflicts with eight translation files. Anything that is not
// German falls back to English, the same rule the generated localizations use.

import 'package:flutter/widgets.dart';

import '../l10n/app_localizations.dart';
import '../l10n/display_text.dart';

/// True when the app is showing German.
bool plusIsGerman(BuildContext c) =>
    (AppLocalizations.of(c)?.localeName ?? '').toLowerCase().startsWith('de');

/// [en] or [de], by the app's current language.
String tr(BuildContext c, String en, String de) =>
    plusIsGerman(c) ? de : en;

/// [e] in words for the screen: without the class name Dart puts in front
/// ("Exception: …", "Bad state: …"), and in the app's language where there is
/// a text for it.
String errorText(AppLocalizations? l, Object e) {
  final words = '$e'.replaceFirst(
      RegExp(r'^(?:(?:\w*Exception|Bad state): )+'), '');
  return localizedText(l, words);
}
