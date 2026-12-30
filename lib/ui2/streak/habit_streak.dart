// habit_streak.dart (fork): a habit's streak.
//
// The activity streak's rule (streak_logic.dart) over the days the habit was
// DUE. A day off by its weekday schedule, a day it was retired on and a sick
// day are not part of the run: they neither count nor break it, unless it was
// done on them, and then they count. Of the days that are left, one miss in
// seven is kept and two in a row end the run, the same as for workouts.
//
// "Today" is the LOG day (it turns at 04:00 unless Settings says otherwise),
// because that is the day a tick lands on. Nothing is stored: a tick filled in
// for yesterday mends the run.

import 'package:flutter/foundation.dart';

import '../../data/journal_fields.dart';
import '../../data/local_repository.dart';
import 'streak_loader.dart' show sickDaysOf;
import 'streak_logic.dart';

/// Minutes a day done stands for in the shared heat levels: a tick is a whole
/// day, not an amount.
const int _kDoneMinutes = 60;

/// One habit with its streak, and what its page draws from.
@immutable
class HabitStreak {
  const HabitStreak._(this.habit, this.data, this.done, this.sick);

  /// The streak of [habit] as of [today], from every day it was [done].
  factory HabitStreak.of(
    JournalFieldSpec habit,
    Set<String> done, {
    required String today,
    Set<String> sick = const {},
  }) =>
      HabitStreak._(
        habit,
        buildStreak(
          minutesByDay: {for (final d in done) d: _kDoneMinutes},
          workoutsByDay: {for (final d in done) d: 1},
          today: today,
          weekday: DateTime.parse(today).weekday,
          skip: (d) => sick.contains(d) || !_due(habit, d),
          windowFromFirst: true,
        ),
        done,
        sick,
      );

  final JournalFieldSpec habit;
  final StreakData data;
  final Set<String> done, sick;

  /// Whether [day] asks nothing of the habit: not its weekday, retired, or the
  /// user was ill.
  bool off(String day) => sick.contains(day) || !_due(habit, day);

  /// The first day it was ever done, or null.
  String? get since => done.isEmpty
      ? null
      : done.reduce((a, b) => a.compareTo(b) <= 0 ? a : b);
}

bool _due(JournalFieldSpec h, String day) =>
    h.askedOn(day) && h.scheduledOn(DateTime.parse(day));

/// The streaks of [habits] as of [today], by key. A read that fails is no
/// streaks: the ticks themselves must not go down with it.
///
/// ponytail: every habit's whole history, on every tick. About 1 ms per habit
/// and 100 days on a PC, so ten habits over several years would be felt on a
/// phone; keep the runs in memory and redo only the ticked one if it comes to
/// that.
Future<Map<String, HabitStreak>> loadHabitStreaks(
  LocalRepository repo,
  Iterable<JournalFieldSpec> habits, {
  required String today,
}) async {
  if (habits.isEmpty) return const {};
  try {
    final sick = await sickDaysOf(repo);
    return {
      for (final h in habits)
        h.key: HabitStreak.of(
          h,
          {
            for (final e in (await repo.journalFieldByDay(h.key)).entries)
              if (e.value >= 1) e.key,
          },
          today: today,
          sick: sick,
        ),
    };
  } catch (_) {
    return const {};
  }
}

/// The tier a tick has just reached: [after] is above [before]. Null when it
/// is not, or when the streak before the tick is not known.
int? habitTierReached(HabitStreak? before, HabitStreak? after) =>
    before != null && after != null && after.data.tier > before.data.tier
        ? after.data.tier
        : null;
