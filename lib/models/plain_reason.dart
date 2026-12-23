// Edge+ (fork): why a night has no breathing rate or no temperature, in plain
// words.
//
// The breathing estimator writes its reasons for whoever debugs it ("HF peak
// unstable across the window's own sub-windows — only 14 of 40 …"), and
// `whyFromNote` passes prose through, so that is what a person read, in English
// whatever the app's language. Only the notes named here are reworded. Every
// other sentence still passes through as written.
//
// The German lives beside the English instead of in the .arb files, as all of
// the fork's texts do (see plus_text.dart): `localizedText` asks
// [plainReasonDe] for it, so every screen that shows a reason has both.

/// The plain sentence for one of the breathing estimator's [note]s, else null.
String? plainReason(String note) {
  for (final (part, sentence) in _breathing) {
    if (note.contains(part)) return sentence;
  }
  return null;
}

/// German for a sentence this file translates, else null.
String? plainReasonDe(String text) => _german[text];

const _slowHeart =
    'Your heart beat too slowly in this night to tell a normal breathing rate '
    'from a faster one.';
const _roughBeats =
    'Too many heartbeats of this night were missed or misread to read your '
    'breathing from them. That often happens when the band sits loosely or you '
    'move a lot.';
const _noRhythm =
    'No clear breathing rhythm showed in the heartbeat of this night.';
const _noAgreement =
    'The five-minute stretches of this night did not agree on one breathing '
    'rate, so none is shown.';
// Heart rate variability and the breathing-pause screen say this one too, so it
// does not name breathing.
const _badTimes =
    'The heartbeats of this night carry wrong times, so this cannot be worked '
    'out from them.';

/// Skin temperature: recorded, but too much of the night was not skin. Said by
/// `need_input:name=settled_skin_temp`.
const kUnsettledSkinTemp =
    'For more than a fifth of this night the sensor was much colder than your '
    'skin, for example because the band was off or loose. Such a night is left '
    'out.';

/// What a note says → the sentence. First match wins, so the reasons inside a
/// "no stable peak" note stand before that note's own opening words.
const _breathing = [
  ('RSA peak unreliable', _roughBeats),
  ('covered by clean beats', _roughBeats),
  ('fewer than 30 beats', _roughBeats),
  ('too few beats for an RSA', _roughBeats),
  ('can tell breathing from', _slowHeart),
  ('could be an alias of', _slowHeart),
  ('beat rate too low', _slowHeart),
  ('no stable HF respiratory peak', _noRhythm),
  ("HF peak unstable across the window's own sub-windows", _noAgreement),
  ('regressing beat time', _badTimes),
  ('non-finite beat time', _badTimes),
  ('degenerate beat times', _badTimes),
];

const _german = {
  _slowHeart:
      'Dein Herz schlug in dieser Nacht zu langsam, um eine normale '
          'Atemfrequenz von einer schnelleren zu unterscheiden.',
  _roughBeats:
      'In dieser Nacht fehlten zu viele Herzschläge oder wurden falsch '
          'gelesen, um die Atmung daraus abzulesen. Das passiert oft, wenn das '
          'Band locker sitzt oder du dich viel bewegst.',
  _noRhythm:
      'Im Herzschlag dieser Nacht war kein klarer Atemrhythmus zu erkennen.',
  _noAgreement:
      'Die Fünf-Minuten-Abschnitte dieser Nacht ergaben keine einheitliche '
          'Atemfrequenz, deshalb wird keine angezeigt.',
  _badTimes:
      'Die Herzschläge dieser Nacht haben falsche Zeitangaben, deshalb lässt '
          'sich dieser Wert nicht daraus berechnen.',
  // Two of upstream's sentences that have no translation there.
  'No skin temperature was recorded for this night.':
      'In dieser Nacht wurde keine Hauttemperatur aufgezeichnet.',
  'The resting heart rate is outside the range this can use.':
      'Der Ruhepuls liegt außerhalb des Bereichs, mit dem das berechnet '
          'werden kann.',
  kUnsettledSkinTemp:
      'Mehr als ein Fünftel dieser Nacht war der Sensor viel kälter als deine '
          'Haut, zum Beispiel weil das Band ab war oder locker saß. So eine '
          'Nacht zählt nicht.',
};
