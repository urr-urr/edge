# Edge+ — persönliche Variante von OpenStrap Edge

Basis: [OpenStrap/edge](https://github.com/OpenStrap/edge) `main` (0.13.0).
Eigene App-ID (`wtf.openstrap.openstrap_edge.plus`, Name „Edge+“), damit sie
**neben** der offiziellen App installiert werden kann.

## Was anders ist

| Bereich | Änderung | Wo im Code |
|---|---|---|
| Habits / Stimmung / Journal | Auf der Startseite als **Check-in**, für jeden Tag bearbeitbar (Gestern/Heute-Umschalter; vor 04:00 ist „Gestern“ vorausgewählt). In Wellness → Mind/Habits gibt es einen Tageswähler für die letzten 14 Tage. | `lib/ui2/screens/day_check_in.dart`, `wellness_screen.dart`, `data/day_label.dart` (`checkInDayLabel`) |
| Wecker | Nach dem Band-Wecker vibriert das Band alle 35 s erneut, bis der Puls 15 s lang ≥ 90 bpm (einstellbar) liegt; max. 20 min. Zusätzlich ein echter **Handy-Wecker** (Weckton in Schleife, auch bei „Nicht stören“) 2 min danach (einstellbar), der bei „wach erkannt“ abgesagt wird. Funktioniert auch mit Smart Wake. | `lib/state/wake_guard.dart`, `ui2/profile/wake_settings.dart`, `notify/notification_service.dart` |
| Benachrichtigungen | Die Empfänger für **geplante** Benachrichtigungen fehlten im Android-Manifest → geplante Erinnerungen kamen auf Android nie an. Nachgetragen. | `android/app/src/main/AndroidManifest.xml` |
| Sync | Einstellbar: Intervall (15 min … 4 h), Sync beim Öffnen an/aus, **Nachtpause** ab Uhrzeit (oder ab „Ich gehe schlafen“) bis X min vor dem Wecker (ohne Wecker: feste Uhrzeit). Manueller Sync geht immer. | `lib/sync/sync_schedule.dart`, `sync_policy.dart` (`BackfillPolicy.shouldRun`), `ui2/profile/sync_schedule_screen.dart` |
| Schnelleinstellungen | Kachel **„Ich gehe schlafen“**: speichert „im Bett“ = jetzt + 1 min, startet die Nachtpause. Kachel **„Nachts wach“**: antippen beim Aufwachen, nochmal beim Wieder-Einschlafen – zählt als Wachphase in der Auswertung. | `android/.../BedtimeTileService.kt`, `NightWakeTileService.kt`, `lib/sync/bedtime_marks.dart` |
| Schlaf | Karte **„Ablauf der Nacht“** (Im Bett → Eingeschlafen → Wach → Wieder eingeschlafen → … → Aufgestanden) mit **Editor zum Selbst-Eintragen**. Eigene Einträge zählen: Bett/Aufstehen setzen das Schlaffenster (Neu-Auswertung), jede eingetragene Wachzeit wird in der Phasenliste zu „wach“ und Schlafdauer, Effizienz, Phasen, Aufwach-Zahl werden neu berechnet. | `lib/ui2/screens/night_edit.dart`, `night_timeline.dart`, `lib/data/night_log.dart` (`applyUserWake`), Einhängepunkt in `derivation_engine.dart` (`_prepareTargetDay`) |
| Aufgewacht = Nacht zu Ende | „Endgültig wach“ oder „Aufgestanden“ (auch nur eins davon) beendet die Nacht: Statt noch eine Stunde „Schläft…“ kommt die Erholung, sobald die Banddaten bis zu dieser Uhrzeit da sind. Fehlen sie noch, steht „Wird abgeschlossen“ und es wird sofort gesynct. Läuft die Nacht noch, füllt der Editor Aufwach- und Aufsteh-Zeit nicht mehr vor. | `data/night_log.dart` (`userWakeFor`), `derivation_engine.dart` (`overnightSettled`, `recoveryStateOf`), `ui2/screens/night_edit.dart` |
| Band-Benachrichtigungen | Solange „Nicht stören“ (egal welcher Modus) an ist, vibriert keine Benachrichtigung am Band, auch keine, die das Handy als Ausnahme durchlässt (Schalter „Ausnahmen trotzdem vibrieren“, Standard aus), und auch die Trink- und Beweg-Erinnerungen nicht. Antwortet Android nicht, bleibt das Band still. Die Einstellungen zeigen, ob „Nicht stören“ erkannt ist und was mit der letzten Benachrichtigung passiert ist. Sonst: Was eine pausierte App zurückhält, vibriert nicht, ebenso lautlose Benachrichtigungen (Kanal oder Chat auf „Lautlos“). Nur wirklich neue Nachrichten vibrieren, erneut angezeigte alte (z. B. WhatsApp beim Öffnen eines anderen Chats) nicht. Von der Schlafenszeit bis zum Wecker (Smart Wake zählt) oder bis zum Eintrag „wach“ bleibt das Band still; ohne Wecker bis zu einer Uhrzeit. Abschaltbar. | `lib/notify/relay_posts.dart`, `relay_night.dart`, `notification_relay.dart`, `android/.../RelayPosts.kt`, `ui2/profile/band_notifications.dart` |
| Schritte (Health Connect) | Stunden, die der Handy-Zähler nicht kennt (vor dem Einschalten, nach Neustart), werden aus Health Connect gefüllt — nur fremde Quellen, pro Stunde die beste einzelne Quelle (kein Doppelzählen). Knopf „Frühere Schritte aus Health Connect“ (30 Tage). | `lib/health/health_connect_steps.dart`, `phone_pedometer.dart` |
| Schritte pro Wachtag | Schritte zählen vom Aufwachen bis zum nächsten Aufwachen statt 0–24 Uhr (abschaltbar): Startseite, Aufschlüsselung, Verlauf/Durchschnitt und Ziel-Meldung. Nach Mitternacht läuft der alte Tag weiter, bis du aufwachst. Aufwachen = ausgewertete Nacht, sonst eigener Eintrag, sonst Wecker, sonst Ende der langen Pause ohne Schritte, notfalls (nachmittags) 04:00. Reine Anzeige; Kalorien, CSV-Export etc. bleiben auf Kalendertagen. | `lib/data/wake_day_steps.dart`, `home_screen.dart` (`wakeDayStepsOr`), `local_repository_impl.dart` (`getDaySteps`, `getChart`), `day_steps.dart` |
| Band-Timer & Routinen | **Timer** („in 20 min vibrieren“) und **Routinen** („in 5 und in 11 min vibrieren“; Minuten ab Start, Sekunden als `1:30`). Stärke pro Routine: kurz, doppelt oder wie der Wecker (am Band ausprobierbar). Vibriert auch bei „Nicht stören“ und bei geschlossener App (exakter Android-Alarm, Zustellung über die Band-Verbindung). Ist das Band zum Zeitpunkt nicht verbunden (max. 2 min Nachfrist), fällt die Vibration still aus – nichts am Handy. Erreichbar über den Abschnitt „Band-Timer“ auf Heute, Einstellungen → Timer & Routinen, **3 Schnelleinstellungs-Kacheln** „Band-Timer 1–3“ (je eine Routine zuweisbar; Tippen startet/stoppt; ab Android 13 fragt die App direkt nach dem Hinzufügen), Verknüpfung auf dem Startbildschirm und langes Drücken auf das App-Symbol (erste 4 Routinen). | `android/.../BandTimers.kt` (Speicher, Alarm, Kanal), `BandTimerTiles.kt` (Kacheln, Empfänger, Verknüpfungs-Aktivität), `lib/state/band_timers.dart`, `app_state.dart` (`_deliverTimerBuzz`), `lib/ui2/screens/band_timers.dart` |

Tests: `test/plus_features_test.dart`, `plus_night_log_test.dart`, `plus_hc_steps_fallback_test.dart`, `plus_restore_rollback_copy_test.dart`, `plus_relay_test.dart`, `plus_user_wake_test.dart`, `plus_wake_day_steps_test.dart`, `plus_band_timers_test.dart`.

## Daten aus der offiziellen App übernehmen

1. Offizielle App: Einstellungen → Daten → **Datenbank exportieren** (`.db`).
2. Edge+ installieren, beim Start „Importieren“ wählen (oder Einstellungen → Daten → Importieren) und die `.db` auswählen.
3. Offizielle App beenden/deinstallieren — nur **eine** App darf das Band gleichzeitig verbinden. Dann in Edge+ das Band koppeln.

## Bauen

```
flutter build apk --release
```
Signiert wird mit `android/key.properties` (nicht im Repo).
