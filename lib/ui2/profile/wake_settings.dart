// Settings for the wake guard and the phone alarm behind it (fork addition).
// The behaviour itself lives in lib/state/wake_guard.dart.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../../notify/notification_service.dart';
import '../../state/alarm_skip.dart';
import '../../state/app_state.dart';
import '../../state/clock_format.dart' show formatClockOf;
import '../../state/prefs.dart';
import '../../state/smart_wake_need.dart';
import '../../state/wake_guard.dart';
import '../plus_text.dart';
import '../ui2.dart';
import 'profile.dart' show SetRow, settingsGroup;

class WakeGuardSettings extends StatefulWidget {
  const WakeGuardSettings({super.key});

  @override
  State<WakeGuardSettings> createState() => _WakeGuardSettingsState();
}

class _WakeGuardSettingsState extends State<WakeGuardSettings> {
  void _changed() {
    context.read<AppState>().wakeSettingsChanged();
    setState(() {});
  }

  Future<void> _pick<T>(
    String title,
    List<T> options,
    T current,
    String Function(T) label,
    void Function(T) save,
  ) async {
    final picked = await showModalBottomSheet<T>(
      context: context,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.all(S.x4),
              child: Text(title, style: F.body.copyWith(fontWeight: FontWeight.w700)),
            ),
            for (final o in options)
              ListTile(
                title: Text(label(o)),
                trailing: o == current ? const Icon(Icons.check) : null,
                onTap: () => Navigator.of(c).pop(o),
              ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    save(picked);
    _changed();
  }

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final app = c.watch<AppState>();
    final on = WakeSettings.enabled;
    final hr = WakeSettings.hrThreshold;
    final backup = WakeSettings.backupMin;
    String backupLabel(int m) => m == 0
        ? tr(c, 'Off', 'Aus')
        : tr(c, '$m min after the band', '$m min nach dem Band');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: S.x5),
        if (app.wakeGuardActive) ...[
          StatusCard(
            tr(c, 'Waking you up', 'Weckt dich gerade'),
            tr(
              c,
              'The band buzzes again until your heart rate stays at $hr bpm '
                  'or above for ${WakeSettings.holdSec} s.',
              'Das Band vibriert erneut, bis dein Puls ${WakeSettings.holdSec} s '
                  'lang bei mindestens $hr bpm liegt.',
            ),
            icon: LucideIcons.alarmClock,
            fix: tr(c, 'I am awake', 'Ich bin wach'),
            onFix: () => unawaited(app.stopWakeGuard()),
          ),
          const SizedBox(height: S.x3),
        ],
        settingsGroup(c, tr(c, 'Until I am up', 'Bis ich wach bin'), [
          SetRow(
            LucideIcons.vibrate,
            C.orange,
            tr(c, 'Keep buzzing', 'Weiter vibrieren'),
            sub: tr(
              c,
              'After the alarm, the band buzzes again every '
                  '${WakeSettings.rebuzzSec} s until your pulse shows you are up '
                  '(at most ${WakeSettings.maxMin} min).',
              'Nach dem Wecken vibriert das Band alle ${WakeSettings.rebuzzSec} s '
                  'erneut, bis dein Puls zeigt, dass du wach bist '
                  '(höchstens ${WakeSettings.maxMin} min).',
            ),
            chevron: false,
            trailing: Switch(
              value: on,
              onChanged: (v) {
                Prefs.setBool(WakeSettings.kEnabled, v);
                _changed();
              },
            ),
          ),
          if (on) ...[
            SetRow(
              LucideIcons.heartPulse,
              C.red,
              tr(c, 'Awake from', 'Wach ab'),
              sub: tr(
                c,
                'Heart rate held for ${WakeSettings.holdSec} s',
                'Puls, ${WakeSettings.holdSec} s lang gehalten',
              ),
              value: '$hr bpm',
              chevron: false,
              onTap: () => _pick<int>(
                tr(c, 'Awake from', 'Wach ab'),
                WakeSettings.hrChoices,
                hr,
                (v) => '$v bpm',
                (v) => Prefs.setInt(WakeSettings.kHr, v),
              ),
            ),
            SetRow(
              LucideIcons.smartphone,
              C.blue,
              tr(c, 'Phone alarm', 'Handy-Wecker'),
              sub: tr(
                c,
                'Rings on the phone (alarm sound) unless you are up by then. '
                    'Also rings if the phone never heard the band.',
                'Klingelt am Handy (Weckton), falls du bis dahin nicht wach '
                    'bist – auch dann, wenn das Handy das Band nicht erreicht.',
              ),
              value: backupLabel(backup),
              chevron: false,
              onTap: () => _pick<int>(
                tr(c, 'Phone alarm', 'Handy-Wecker'),
                WakeSettings.backupChoices,
                backup,
                backupLabel,
                (v) => Prefs.setInt(WakeSettings.kBackupMin, v),
              ),
            ),
          ],
        ]),
        if (on && backup > 0) ...[
          const SizedBox(height: S.x2),
          Text(
            tr(
              c,
              'The phone alarm needs notification permission. Test it once: '
                  'it rings in about 10 seconds.',
              'Der Handy-Wecker braucht die Benachrichtigungs-Erlaubnis. '
                  'Teste ihn einmal: Er klingelt in etwa 10 Sekunden.',
            ),
            style: F.cap.copyWith(color: p.ink3),
          ),
          const SizedBox(height: S.x2),
          BigButton(
            tr(c, 'Test the phone alarm', 'Handy-Wecker testen'),
            icon: LucideIcons.bellRing,
            color: C.blue,
            soft: true,
            onTap: () async {
              final ok = await NotificationService.instance.scheduleWakeBackup(
                at: DateTime.now().add(const Duration(seconds: 10)),
                title: WakeBackup.title,
                body: WakeBackup.body,
                stopLabel: WakeBackup.stopLabel,
                allowPrompt: true,
              );
              if (!c.mounted) return;
              ScaffoldMessenger.of(c).showSnackBar(SnackBar(
                content: Text(ok
                    ? tr(c, 'Rings in about 10 seconds', 'Klingelt in etwa 10 Sekunden')
                    : tr(c, 'Could not schedule — check notification permission',
                        'Nicht geplant – Benachrichtigungs-Erlaubnis prüfen')),
              ));
            },
          ),
        ],
        const SizedBox(height: S.x4),
        settingsGroup(c, 'Smart Wake', [
          SetRow(
            LucideIcons.moon,
            C.purple,
            tr(c, 'Only once the sleep need is met',
                'Erst wenn der Schlafbedarf erreicht ist'),
            sub: tr(
              c,
              'Wakes you early in the window only after you slept your sleep '
                  'need tonight. Otherwise the band wakes you at the set time.',
              'Weckt im Smart-Wake-Fenster nur früher, wenn du heute Nacht '
                  'deinen Schlafbedarf geschlafen hast. Sonst weckt das Band '
                  'zur eingestellten Zeit.',
            ),
            chevron: false,
            trailing: Switch(
              value: SmartWakeNeed.enabled,
              onChanged: (v) {
                Prefs.setBool(SmartWakeNeed.kEnabled, v);
                setState(() {});
              },
            ),
          ),
          // Needs the wake guard: it is what sees you up.
          if (on)
            SetRow(
              LucideIcons.alarmClockOff,
              C.green,
              tr(c, 'No second alarm once you are up',
                  'Kein zweites Wecken, wenn du wach bist'),
              sub: tr(
                c,
                'When smart wake woke you early and your pulse (or Stop) '
                    'shows you are up before the set time, the band does not '
                    'buzz again at that time. The next alarm stays set.',
                'Hat Smart Wake dich früher geweckt und zeigt dein Puls (oder '
                    '„Stopp“) vor der eingestellten Zeit, dass du wach bist, '
                    'vibriert das Band zu dieser Zeit nicht noch einmal. Der '
                    'nächste Wecker bleibt gestellt.',
              ),
              chevron: false,
              trailing: Switch(
                value: AlarmSkip.enabled,
                onChanged: (v) {
                  Prefs.setBool(AlarmSkip.kEnabled, v);
                  setState(() {});
                },
              ),
            ),
        ]),
        if (_skipStatus(c) case final s?)
          Padding(
            padding: const EdgeInsets.only(top: S.x2),
            child: Text(s, style: F.cap.copyWith(color: p.ink3)),
          ),
        ValueListenableBuilder<SmartWakeNeedCheck?>(
          valueListenable: SmartWakeNeed.last,
          builder: (c, last, _) {
            final text = _needStatus(c, last);
            if (text == null) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(top: S.x2),
              child: Text(text, style: F.cap.copyWith(color: p.ink3)),
            );
          },
        ),
      ],
    );
  }

  /// The alarm passed over after an early wake, while that is recent.
  String? _skipStatus(BuildContext c) {
    final e = AlarmSkip.skippedEpoch;
    if (e == null) return null;
    final at = DateTime.fromMillisecondsSinceEpoch(e * 1000);
    if (DateTime.now().difference(at) > const Duration(hours: 16)) return null;
    final hm = formatClockOf(at);
    return tr(c, 'Skipped: the alarm at $hm — you were already up.',
        'Ausgelassen: der Wecker um $hm – du warst schon wach.');
  }

  /// The last live decision, when it was made in the last 12 hours.
  String? _needStatus(BuildContext c, SmartWakeNeedCheck? last) {
    if (last == null ||
        DateTime.now().difference(last.at) > const Duration(hours: 12)) {
      return null;
    }
    String hm(num min) {
      final m = min.round();
      return '${m ~/ 60}:${(m % 60).toString().padLeft(2, '0')} h';
    }

    final at =
        '${last.at.hour.toString().padLeft(2, '0')}:${last.at.minute.toString().padLeft(2, '0')}';
    final slept = last.sleptSec == null ? null : hm(last.sleptSec! / 60);
    final need = last.needMin == null ? null : hm(last.needMin!);
    return switch (last.gate) {
      SmartWakeNeedGate.met => tr(c, 'At $at: $slept of $need slept — may wake early.',
          'Um $at: $slept von $need geschlafen – darf früher wecken.'),
      SmartWakeNeedGate.notMet => tr(
          c,
          'At $at: $slept of $need slept — no early wake.',
          'Um $at: $slept von $need geschlafen – nicht früher wecken.'),
      SmartWakeNeedGate.sleepUnknown => tr(
          c,
          'At $at: tonight was not analysed yet — no early wake.',
          'Um $at: Die Nacht war noch nicht ausgewertet – nicht früher wecken.'),
      SmartWakeNeedGate.needUnknown => tr(
          c,
          'No sleep need learned yet — smart wake goes by light sleep alone.',
          'Noch kein Schlafbedarf bekannt – Smart Wake richtet sich nur nach '
              'leichtem Schlaf.'),
    };
  }
}
