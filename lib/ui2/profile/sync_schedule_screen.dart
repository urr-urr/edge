// Settings → The band → Sync schedule (fork addition).
// The rules themselves live in lib/sync/sync_schedule.dart.

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../../state/app_state.dart';
import '../../state/clock_format.dart' show formatClockOf;
import '../../state/prefs.dart';
import '../../sync/bedtime_marks.dart';
import '../../sync/sync_schedule.dart';
import '../plus_text.dart';
import '../screens/metric_detail.dart' show detailScaffold;
import '../ui2.dart';
import 'profile.dart' show SetRow, settingsGroup;

class SyncScheduleScreen extends StatefulWidget {
  const SyncScheduleScreen({super.key});

  @override
  State<SyncScheduleScreen> createState() => _SyncScheduleScreenState();
}

class _SyncScheduleScreenState extends State<SyncScheduleScreen> {
  String _clock(int minuteOfDay) => formatClockOf(
        DateTime(2000, 1, 1, minuteOfDay ~/ 60, minuteOfDay % 60),
      );

  String _interval(BuildContext c, int m) => m < 60
      ? tr(c, 'Every $m min', 'Alle $m min')
      : m == 60
          ? tr(c, 'Every hour', 'Stündlich')
          : tr(c, 'Every ${m ~/ 60} h', 'Alle ${m ~/ 60} h');

  Future<void> _pick<T>(String title, List<T> options, T current,
      String Function(T) label, void Function(T) save) async {
    final picked = await showModalBottomSheet<T>(
      context: context,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          Padding(
            padding: const EdgeInsets.all(S.x4),
            child: Text(title,
                style: F.body.copyWith(fontWeight: FontWeight.w700)),
          ),
          for (final o in options)
            ListTile(
              title: Text(label(o)),
              trailing: o == current ? const Icon(Icons.check) : null,
              onTap: () => Navigator.of(c).pop(o),
            ),
        ]),
      ),
    );
    if (picked == null || !mounted) return;
    save(picked);
    setState(() {});
  }

  Future<void> _pickTime(String help, int current, String key) async {
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: current ~/ 60, minute: current % 60),
      helpText: help,
    );
    if (t == null || !mounted) return;
    Prefs.setInt(key, t.hour * 60 + t.minute);
    setState(() {});
  }

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final app = c.watch<AppState>();
    final interval = SyncSchedule.intervalMin;
    final pause = SyncSchedule.nightPause;
    final window = SyncSchedule.currentPause();
    final alarm = app.alarmEpoch;

    return detailScaffold(c, tr(c, 'Sync schedule', 'Sync-Zeitplan'), [
      Text(
        tr(
          c,
          'The band stores days of data on its own, so syncing less often '
              'loses nothing — it only arrives later. Fewer syncs mean less '
              'radio time and fewer re-analyses, which is most of what the '
              'app costs in battery. Pulling down on Today always syncs.',
          'Das Band speichert selbst mehrere Tage Daten. Seltener zu syncen '
              'kostet also nichts – die Daten kommen nur später an. Weniger '
              'Syncs heißt weniger Funk und weniger Neuberechnungen, und das '
              'ist der Großteil des Akkuverbrauchs der App. Herunterziehen auf '
              '„Heute“ synct immer sofort.',
        ),
        style: F.cap.copyWith(color: p.ink3, height: 1.45),
      ),
      settingsGroup(c, tr(c, 'During the day', 'Tagsüber'), [
        SetRow(
          LucideIcons.refreshCw,
          C.blue,
          tr(c, 'Sync', 'Synchronisieren'),
          value: _interval(c, interval),
          chevron: false,
          onTap: () => _pick<int>(
            tr(c, 'Sync', 'Synchronisieren'),
            SyncSchedule.intervalChoices,
            interval,
            (v) => _interval(c, v),
            (v) => Prefs.setInt(SyncSchedule.kIntervalMin, v),
          ),
        ),
        SetRow(
          LucideIcons.smartphone,
          C.green,
          tr(c, 'Sync when the app opens', 'Beim Öffnen der App syncen'),
          sub: tr(
            c,
            'Off: opening the app shows what is there and the next sync '
                'comes at its interval.',
            'Aus: Beim Öffnen wird angezeigt, was da ist; der nächste Sync '
                'kommt im Intervall.',
          ),
          chevron: false,
          trailing: Switch(
            value: SyncSchedule.syncOnOpen,
            onChanged: (v) {
              Prefs.setBool(SyncSchedule.kSyncOnOpen, v);
              setState(() {});
            },
          ),
        ),
      ]),
      settingsGroup(c, tr(c, 'At night', 'Nachts'), [
        SetRow(
          LucideIcons.moon,
          C.indigo,
          tr(c, 'Night pause', 'Nachtpause'),
          sub: tr(
            c,
            'No automatic sync from bedtime until shortly before your alarm.',
            'Kein automatischer Sync von der Schlafenszeit bis kurz vor dem '
                'Wecker.',
          ),
          chevron: false,
          trailing: Switch(
            value: pause,
            onChanged: (v) {
              Prefs.setBool(SyncSchedule.kNightPause, v);
              setState(() {});
            },
          ),
        ),
        if (pause) ...[
          SetRow(
            LucideIcons.bedDouble,
            C.indigo,
            tr(c, 'From', 'Ab'),
            sub: tr(
              c,
              'Or earlier, when you tap "Going to bed".',
              'Oder früher, wenn du „Ich gehe schlafen“ antippst.',
            ),
            value: _clock(SyncSchedule.pauseFromMin),
            chevron: false,
            onTap: () => _pickTime(
              tr(c, 'NIGHT PAUSE FROM', 'NACHTPAUSE AB'),
              SyncSchedule.pauseFromMin,
              SyncSchedule.kPauseFromMin,
            ),
          ),
          SetRow(
            LucideIcons.alarmClock,
            C.orange,
            tr(c, 'Resume before the alarm', 'Wieder syncen vor dem Wecker'),
            value: tr(c, '${SyncSchedule.pauseLeadMin} min',
                '${SyncSchedule.pauseLeadMin} min'),
            chevron: false,
            onTap: () => _pick<int>(
              tr(c, 'Resume before the alarm', 'Wieder syncen vor dem Wecker'),
              SyncSchedule.leadChoices,
              SyncSchedule.pauseLeadMin,
              (v) => '$v min',
              (v) => Prefs.setInt(SyncSchedule.kPauseLeadMin, v),
            ),
          ),
          SetRow(
            LucideIcons.sunrise,
            C.yellow,
            tr(c, 'Without an alarm, until', 'Ohne Wecker bis'),
            value: _clock(SyncSchedule.pauseUntilMin),
            chevron: false,
            onTap: () => _pickTime(
              tr(c, 'NIGHT PAUSE UNTIL', 'NACHTPAUSE BIS'),
              SyncSchedule.pauseUntilMin,
              SyncSchedule.kPauseUntilMin,
            ),
          ),
        ],
      ]),
      if (pause) ...[
        const SizedBox(height: S.x2),
        Text(
          window != null
              ? tr(c, 'Paused now, until ${formatClockOf(window.end)}.',
                  'Gerade pausiert, bis ${formatClockOf(window.end)}.')
              : alarm == null
                  ? tr(
                      c,
                      'No alarm is set, so tonight the pause ends at '
                          '${_clock(SyncSchedule.pauseUntilMin)}.',
                      'Kein Wecker gestellt – heute Nacht endet die Pause um '
                          '${_clock(SyncSchedule.pauseUntilMin)}.')
                  : tr(
                      c,
                      'Tonight the pause ends ${SyncSchedule.pauseLeadMin} min '
                          'before your alarm.',
                      'Heute Nacht endet die Pause ${SyncSchedule.pauseLeadMin} '
                          'min vor deinem Wecker.'),
          style: F.cap.copyWith(color: p.ink3),
        ),
      ],
      const SizedBox(height: S.x5),
      BigButton(
        tr(c, 'I am going to bed now', 'Ich gehe jetzt schlafen'),
        icon: LucideIcons.bedDouble,
        color: C.indigo,
        soft: true,
        onTap: () async {
          final at = DateTime.now().add(const Duration(minutes: 1));
          await BedtimeMarks.add(at);
          if (!c.mounted) return;
          setState(() {});
          ScaffoldMessenger.of(c).showSnackBar(SnackBar(
            content: Text(tr(c, 'Good night — in bed from ${formatClockOf(at)}',
                'Gute Nacht – im Bett ab ${formatClockOf(at)}')),
          ));
        },
      ),
      const SizedBox(height: S.x2),
      Text(
        tr(
          c,
          'Faster: add the "Going to bed" tile to Quick Settings (swipe down '
              'twice, edit the tiles).',
          'Schneller: Füge die Kachel „Ich gehe schlafen“ zu den '
              'Schnelleinstellungen hinzu (zweimal herunterwischen, Kacheln '
              'bearbeiten).',
        ),
        style: F.cap.copyWith(color: p.ink3),
      ),
    ]);
  }
}
