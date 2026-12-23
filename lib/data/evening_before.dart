// The part of a night that lies before midnight (fork addition).
//
// A day's curves run from midnight to midnight, and a night belongs to the day
// it ends on. So the signals of a night that began at 22:50 started at 00:00:
// "Through the night" left its first hour empty, the lines began well to the
// right of the start time under them, and the slider read a dash for every
// signal up to midnight. Those minutes are on the day before. This reads them
// from there.
//
// Read-side only: nothing is stored, and no figure is computed from it.

import 'day_label.dart';
import 'db.dart';

class EveningBefore {
  EveningBefore._();

  /// [day], as `getDayTimeline` returns it, with its signals reaching back to
  /// [from] (epoch seconds). [bundleOf] reads a stored day's bundle.
  ///
  /// A day is handed back as it came when the night began after midnight, and
  /// a signal the evening did not record keeps starting where it did.
  static Future<Map<String, dynamic>> join(
    Map<String, dynamic> day, {
    required int? from,
    required Future<Map<String, dynamic>?> Function(String day) bundleOf,
  }) async {
    final date = day['date'], midnight = day['day_start'];
    if (from == null || date is! String || midnight is! int) return day;
    final before = dayLabelBefore(date, 1);
    if (from >= midnight || before == null) return day;

    final series = (await bundleOf(before))?['series'];
    List<Map<String, dynamic>> evening(String curve) => [
          if (series is Map && series[curve] is List)
            for (final e in series[curve] as List)
              if (e is Map && e['t'] is num && e['v'] is num)
                if ((e['t'] as num) >= from && (e['t'] as num) < midnight)
                  {'t': (e['t'] as num).toInt(), 'v': e['v']},
        ];
    List<dynamic> joined(String key, List<Map<String, dynamic>> evening) {
      final own = (day[key] as List?) ?? const [];
      final first = own.isEmpty ? null : own.first;
      // The sleep-only HRV line an old day falls back to covers its evening.
      final until =
          first is Map && first['t'] is num ? first['t'] as num : midnight;
      return [...evening.where((e) => (e['t'] as num) < until), ...own];
    }

    return {
      ...day,
      'hr': joined('hr', evening('hr_curve')),
      'hrv': joined('hrv', [
        // The bounds `getDayTimeline` holds the day's own line to.
        for (final e in evening('hrv_day'))
          if ((e['v'] as num) >= 5 && (e['v'] as num) <= 220) e,
      ]),
      'resp': joined('resp', evening('resp_day')),
      'skin_temp': joined(
          'skin_temp', await _skinTemp(day['skin_temp'], from, midnight)),
    };
  }

  /// Seconds after midnight in which the two scales are compared.
  static const int _overlap = 2 * 3600;

  /// Skin temperature is stored as the distance from ITS day's median, so the
  /// evening's stored values and [own] have different zeros: put side by side
  /// they would jump at midnight without the skin having changed.
  ///
  /// The seconds behind both have one scale. The five minutes just after
  /// midnight are known on either, and the distance between the two is the
  /// day's median. Without the seconds (they are kept for a few days), or where
  /// most of those minutes do not agree on one distance, there is no evening
  /// part: the line then starts at midnight, as it did.
  static Future<List<Map<String, dynamic>>> _skinTemp(
      Object? own, int from, int midnight) async {
    if (own is! List) return const [];
    // Gen4 stores a raw count, gen5 a temperature: the two columns, in the
    // order, the derive takes the day's curve from. Never mixed.
    final rows = await LocalDb.withReadExecutor((db) => db.rawQuery(
          'SELECT rec_ts / 300 AS bin, skin_temp_cand IS NULL AS celsius, '
          'AVG(COALESCE(skin_temp_cand, ROUND(skin_temp_c * 100))) AS v '
          'FROM decoded_onehz WHERE rec_ts >= ? AND rec_ts < ? '
          'AND COALESCE(skin_temp_cand, ROUND(skin_temp_c * 100)) > 0 '
          'AND ${derivableSourceSql()} GROUP BY bin, celsius ORDER BY bin',
          // Whole bins, as the stored ones are: the seconds between [from] and
          // the next full five minutes alone would make a jumpy first point.
          [from - from % 300, midnight + _overlap],
        ));
    for (final celsius in const [0, 1]) {
      final means = {
        for (final r in rows)
          if (r['celsius'] == celsius)
            (r['bin'] as num).toInt() * 300: (r['v'] as num).toDouble(),
      };
      final gaps = [
        for (final e in own)
          if (e is Map && e['v'] is num)
            if (means[e['t']] case final double mean) mean - (e['v'] as num),
      ]..sort();
      if (gaps.length < 3) continue;
      final median = gaps[gaps.length ~/ 2];
      // The stored values are rounded to a tenth.
      final agree = gaps.where((g) => (g - median).abs() <= .1).length;
      if (agree * 2 <= gaps.length) continue;
      return [
        for (final MapEntry(key: t, value: mean) in means.entries)
          if (t < midnight)
            {
              't': t < from ? from : t,
              'v': double.parse((mean - median).toStringAsFixed(1)),
            },
      ];
    }
    return const [];
  }
}
