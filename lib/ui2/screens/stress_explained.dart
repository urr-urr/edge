// Edge+ (fork): what the stress number means, how to read it, how it is worked
// out and what it cannot say.
//
// Every figure in the text comes from the calculation itself
// (`stressScoreFromSi`), so a change of the scale changes the explanation with
// it. The formula and the borders are `baevskyStressIndex` in the analytics
// package; test/plus_stress_explained_test.dart holds both to it.

import 'package:flutter/material.dart';

import '../../compute/onehz_pipeline.dart'
    show kStressScoreCeilingSi, kStressScoreFloorSi, stressScoreFromSi;
import '../../l10n/app_localizations.dart';
import '../ui2.dart';
import 'wellness_screen.dart' show stressLevelLabel;

/// Where one level of the stress index ends and the next begins (Baevsky's own
/// borders, for stretches of about five minutes).
const kStressBorders = (normal: 50.0, elevated: 150.0, high: 500.0);

/// The worked example: 40 % of the beats on the most common interval, that
/// interval about 1 s, longest and shortest 0.25 s apart.
const kStressExample = (share: 40.0, common: 1.0, spread: 0.25);

double get kStressExampleIndex =>
    kStressExample.share / (2 * kStressExample.common * kStressExample.spread);

class StressExplained extends StatelessWidget {
  const StressExplained({super.key});

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    int score(double index) => stressScoreFromSi(index)!.round();
    final normal = score(kStressBorders.normal),
        elevated = score(kStressBorders.elevated),
        high = score(kStressBorders.high);
    final index = kStressExampleIndex.round();
    final example = score(kStressExampleIndex);
    final doubling =
        (stressScoreFromSi(200)! - stressScoreFromSi(100)!).round();
    final floor = kStressScoreFloorSi.round(),
        ceiling = kStressScoreCeilingSi.round();

    Text text(String s) =>
        Text(s, style: F.cap.copyWith(color: p.ink2, height: 1.5));
    Widget head(String s) => Padding(
          padding: const EdgeInsets.only(top: S.x4, bottom: S.x1),
          child: Text(s,
              style:
                  F.body.copyWith(color: p.ink, fontWeight: FontWeight.w600)),
        );
    const gap = SizedBox(height: S.x2);
    final l = AppLocalizations.of(c);
    Text level(String range, String raw) =>
        text('$range: ${stressLevelLabel(l, raw) ?? raw}');

    return Section(
      tr(c, 'What this number means', 'Was die Zahl bedeutet'),
      Surface(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            text(tr(
                c,
                'How tense your body was while you slept. A relaxed heart is '
                    'slightly irregular: the time between two beats keeps '
                    'changing. Under strain it beats almost like clockwork. '
                    'The more even your heartbeat, the higher the number.',
                'Wie angespannt dein Körper im Schlaf war. Ein entspanntes '
                    'Herz schlägt leicht unregelmäßig, der Abstand zwischen '
                    'zwei Schlägen ändert sich ständig. Unter Belastung '
                    'schlägt es fast wie ein Uhrwerk. Je gleichmäßiger dein '
                    'Herzschlag, desto höher die Zahl.')),
            head(tr(c, 'How to read it', 'So liest du sie')),
            level(tr(c, 'Up to about $normal', 'Bis etwa $normal'), 'low'),
            level(tr(c, 'About $normal to $elevated',
                'Etwa $normal bis $elevated'), 'normal'),
            level(tr(c, 'About $elevated to $high',
                'Etwa $elevated bis $high'), 'elevated'),
            level(tr(c, 'Above $high', 'Über $high'), 'high'),
            gap,
            text(tr(
                c,
                'Compare it with your own usual range, not with other people. '
                    'One high night says little, several in a row say more. '
                    'Hard or late training, alcohol, too little sleep or an '
                    'infection on its way often push it up.',
                'Vergleiche sie mit deinem eigenen üblichen Bereich, nicht mit '
                    'anderen. Eine einzelne hohe Nacht sagt wenig, mehrere '
                    'hintereinander mehr. Hartes oder spätes Training, '
                    'Alkohol, zu wenig Schlaf oder ein nahender Infekt treiben '
                    'sie oft nach oben.')),
            head(tr(c, 'How it is worked out', 'So wird sie berechnet')),
            text(tr(
                c,
                'It is based on the time between your heartbeats during the '
                    'night. Misread beats are left out, and the night is cut '
                    'into stretches of 256 beats, about five minutes each. '
                    'Each stretch gets a stress index (after Baevsky): the '
                    'share of beats at the most common interval, divided by '
                    'two times that interval times the distance between the '
                    'longest and the shortest interval.',
                'Grundlage ist die Zeit zwischen deinen Herzschlägen in der '
                    'Nacht. Falsch gelesene Schläge fallen heraus, und die '
                    'Nacht wird in Abschnitte von 256 Schlägen geteilt, je '
                    'etwa fünf Minuten. Jeder Abschnitt bekommt einen '
                    'Stressindex (nach Baevsky): der Anteil der Schläge mit '
                    'dem häufigsten Abstand, geteilt durch zweimal diesen '
                    'Abstand mal die Spanne zwischen dem längsten und dem '
                    'kürzesten Abstand.')),
            gap,
            text(tr(
                c,
                'Example: ${kStressExample.share.round()} % of the beats are '
                    'about ${kStressExample.common.round()} second apart, and '
                    'the longest and the shortest interval differ by '
                    '${kStressExample.spread} seconds. '
                    '${kStressExample.share.round()} ÷ (2 × '
                    '${kStressExample.common.round()} × '
                    '${kStressExample.spread}) = $index.',
                'Beispiel: ${kStressExample.share.round()} % der Schläge haben '
                    'etwa ${kStressExample.common.round()} Sekunde Abstand, '
                    'und der längste und der kürzeste Abstand unterscheiden '
                    'sich um ${_de(kStressExample.spread)} Sekunden. '
                    '${kStressExample.share.round()} ÷ (2 × '
                    '${kStressExample.common.round()} × '
                    '${_de(kStressExample.spread)}) = $index.')),
            gap,
            text(tr(
                c,
                'The middle value of all stretches is the index of the night. '
                    'It is put on a scale from 0 to 100: an index of $floor or '
                    'less is 0, $index is $example, $ceiling or more is 100. '
                    'Every doubling of the index adds about $doubling points.',
                'Der mittlere Wert aller Abschnitte ist der Index der Nacht. '
                    'Er wird auf eine Skala von 0 bis 100 übertragen: Ein '
                    'Index bis $floor ergibt 0, $index ergibt $example, ab '
                    '$ceiling sind es 100. Jede Verdopplung des Index bringt '
                    'etwa $doubling Punkte.')),
            head(tr(c, 'What it cannot say', 'Was sie nicht sagt')),
            text(tr(
                c,
                'It does not know how stressed you feel, and it covers the '
                    'night only, not your day. It is read from the pulse at '
                    'your wrist, not from an ECG, and it is not a diagnosis. '
                    'When a night has too few clean heartbeats there is no '
                    'number rather than a guess.',
                'Sie weiß nicht, wie gestresst du dich fühlst, und sie '
                    'beschreibt nur die Nacht, nicht deinen Tag. Sie stammt '
                    'aus dem Puls am Handgelenk, nicht aus einem EKG, und ist '
                    'keine Diagnose. Hat eine Nacht zu wenige saubere '
                    'Herzschläge, gibt es keine Zahl statt einer geschätzten.')),
          ],
        ),
      ),
    );
  }
}

String _de(double v) => '$v'.replaceAll('.', ',');
