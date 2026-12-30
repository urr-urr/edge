# Edge+

A personal Android fork of [OpenStrap Edge](https://github.com/OpenStrap/edge), the app that
reads a WHOOP band without a subscription. Same app, same analytics, plus changes to the
alarm, sleep, sync, check-ins and band notifications. No account, no fees, everything stays on
the phone.

Based on OpenStrap Edge **0.15.0**, merged with its `main` of 30 December 2026. This is an
independent fork: not official, not endorsed and not supported by the OpenStrap project. Please
report problems with Edge+ here, not upstream.

> [!WARNING]
> **Do not reconnect your band to the official WHOOP app.** It can install firmware updates
> automatically, and on WHOOP 5.0 / MG some updates block open-source apps from the band's
> data. Uninstall or disable it. Details, with the evidence and its limits:
> [firmware compatibility](https://github.com/OpenStrap/edge#whoop-firmware-compatibility)
> in the original README.

## What Edge+ adds

**Waking up**

- **Wake guard.** After the band alarm, the band keeps buzzing (every 35 s, for up to 20 min)
  until your pulse stays at 90 bpm or more for 15 s. Threshold adjustable. Works with Smart Wake
  and with every alarm you set.
- **Phone alarm as backup.** A real alarm on the phone, also in Do Not Disturb, two minutes
  later. Cancelled as soon as you are seen awake, otherwise it rings until you press Stop, on the
  lock screen or in the app. It also rings for an alarm the band has not received yet.
- **Smart Wake waits for your sleep need.** It only wakes you early in the window once tonight's
  sleep has reached your learned sleep need; otherwise the band wakes you at the set time.

**Sleep**

- **The night as a timeline.** In bed, asleep, awake, asleep again, up. Enter any of it
  yourself and the night is re-analysed with it.
- **Saying you are up ends the night.** Enter "Woke up for good" or "Got up" and recovery is
  scored as soon as the band's record reaches that time, instead of "Sleeping…" for another hour.
- **Quick Settings tiles.** "Going to bed" and "Awake in the night" record it as it happens.
- **A bedtime that fits your alarm.** Counted back from the next alarm you set, otherwise from
  your usual wake-up time, and it says which of the two it was.
- **Did you go to bed at your usual time?** Next to the time you fell asleep, on the Sleep tab.
- **The whole night in the charts.** Heart rate, HRV, breathing and skin temperature start when
  your night does, not at midnight.
- **Breathing rate and temperature on more nights.** Rough stretches no longer cost the whole
  night its breathing rate, and when a value is missing the app says why.

**Band notifications**

- **Do Not Disturb counts for the band too.** While it is on, no notification buzzes the strap,
  unless you switch its exceptions on.
- **Silent stays silent.** Notifications your phone shows as silent don't buzz the strap either.
- **Only new messages buzz.** An app re-posting what it already showed stays still, as WhatsApp
  does with your other chats when you open one.
- **Quiet until the alarm.** Nothing buzzes from bedtime until the alarm goes off or you enter
  that you are awake. Can be switched off.

**Day to day**

- **Check-in on Today.** Mood, habits and journal on the start screen, for today and past days.
  Until 04:00 they still count for the day before (Profile → App settings → "Day rolls over at").
- **What leads to what.** For each habit, tag, dose, medication, steps and workouts: how resting
  heart rate, HRV, recovery and sleep differed in the night after, and mood, energy and more on
  the same day and the day after — days with it vs without, corrected for the many comparisons.
  Also for nights longer than your average and longer than 8:30 h.
- **Sick days don't distort it.** A day tagged "sick" in the journal, and the nights around it, are
  left out where days are compared, and streaks pause on it.
- **Habit streaks.** Every habit has a streak with the tiers of the workout streak. One missed day
  in seven is forgiven, and days it isn't due don't count.
- **Your mood as a calendar.** Every mood you logged as a heat map, from half a year to all of it.
- **Retire a habit.** Done with one? It is no longer asked for or reminded of, keeps its name and
  its days, and can be brought back any time.
- **The recommended strain on the day's curve.** The range the plan aims for, drawn behind the
  curve of that day, past days included.
- **Stress, explained.** What the number means, how to read it, how it is worked out and what it
  cannot say.
- **Steps per waking day.** Counted from wake-up to wake-up on every screen, never from midnight,
  with gaps filled from Health Connect.
- **Walking counts as active energy.** The phone's steps are billed as minutes at an easy pace,
  except those your heart rate or a workout already covers.
- **Weather and the map on share cards start switched off.** Both tell an outside service roughly
  where you are, and the original has both on from the start, which is also what its
  [PRIVACY.md](PRIVACY.md) says. The live map during a GPS workout, the barcode lookup and the
  crash reports (to the original's Firebase project, no health data) are on, as in the original,
  each with its own switch in the settings.
- **Sync schedule.** Interval from 15 min to 4 h, sync on open on or off, and a pause at night.
- **Search the settings.** At the top of the Profile page. It finds every setting on every page
  below, also under other names, and takes you to its row.
- **Scheduled notifications arrive** on Android, where they used to get lost.

The full list with the code behind each change is in [PLUS.md](PLUS.md) (German). The added
screens are in English and German; other languages fall back to English.

## Devices

Edge+ is built for and used with a **WHOOP 4.0** on **GrapheneOS**. Everything else the original
supports (WHOOP 5.0 and MG) is still in the code but not tested here. The changes are Android
only; iOS is not built from this fork.

| <img src="screenshots/today.png" width="160" alt="Today"> | <img src="screenshots/health.png" width="160" alt="Health"> | <img src="screenshots/sleep.png" width="160" alt="Sleep"> | <img src="screenshots/heart-rate.png" width="160" alt="Resting heart rate"> | <img src="screenshots/workout.png" width="160" alt="Workout"> |
|:--:|:--:|:--:|:--:|:--:|
| Today | Health | Sleep | Heart rate | Workout |

Screenshots are from the original app; the parts it shares with Edge+ look the same.

## Install

There is no published download; [build the APK](#build) and install it.

Edge+ has its own app id (`wtf.openstrap.openstrap_edge.plus`), so it installs **next to** the
official app. To move your data over:

1. In the official app: Profile → Data & storage → **Export** → "Full database", format
   "Database (.db)".
2. In Edge+: choose **Import** on first start (or Profile → Data & storage → Import → "Import a
   file") and pick that file.
3. Close or uninstall the official app, then pair the band in Edge+. Only **one** app can hold
   the band at a time.

For band notifications, Android asks for notification access. Edge+ reads which app posted, when,
and whether the phone itself stays quiet for it; not what a notification says.

## Build

Needs Flutter **3.41.6**, JDK 17 and the Android SDK.

```bash
git clone -b edge-plus https://github.com/urr-urr/edge.git
cd edge
flutter pub get
flutter build apk --release
```

To leave out the AI features (coach, briefings, journal chat) and the community links, add
`--dart-define=EDGE_LEAN=true` to the last command.

Releases are signed with the key named in `android/key.properties`, which is not in the
repository. An update only installs over a build signed with the same key.

Tests for the fork's features:

```bash
flutter test test/plus_*_test.dart
```

How the app works inside is described in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md), and
everything it inherits in [docs/FEATURES.md](docs/FEATURES.md).

## Staying up to date

The fork lives on the `edge-plus` branch and follows upstream by merging:

```bash
git remote add upstream https://github.com/OpenStrap/edge.git
git fetch upstream
git merge upstream/main
```

The fork's own texts sit next to the code (`tr()` from `lib/ui2/plus_text.dart`) instead of in
the translation files, and most of its logic in files of its own, to keep merges simple.

## Guides

Written for the original app, and still valid here:

- [Features](docs/FEATURES.md)
- [AI coach](guides/AI_COACH.md)
- [Tasker integration](guides/TASKER_INTEGRATION.md)
- [Buzz meanings](guides/BUZZ_MEANINGS.md)

## Credit

Nearly all of this is the work of the [OpenStrap](https://github.com/OpenStrap) contributors. If
it is useful to you, [support the original project](https://github.com/OpenStrap/edge#support).
Fixes that are not specific to this fork belong
[upstream](https://github.com/OpenStrap/edge/blob/main/CONTRIBUTING.md).

## Privacy

Everything stays on your phone unless you opt in. Details in [PRIVACY.md](PRIVACY.md).

## Disclaimer

Edge+ is not affiliated with or endorsed by OpenStrap, WHOOP or any device maker. Product names
are trademarks of their owners and are used only to describe compatibility. Not a medical device.

## License

AGPL-3.0, like the original. See [LICENSE](LICENSE). "OpenStrap" and its logo are the project's
marks and are not covered by that license; see [TRADEMARKS.md](TRADEMARKS.md).
