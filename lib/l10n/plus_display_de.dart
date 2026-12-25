// Edge+ (fork): German for screen texts upstream hands to `uiText` without a
// translation in any language, so they stayed English in a German app:
// Connections, sending a workout, and what those services answer.
//
// Kept beside the .arb files instead of in them, like the rest of the fork's
// texts (see ui2/plus_text.dart). `localizedText` asks here first; an entry
// upstream translates later can simply go.

/// German for [text], or null when this file has none.
String? plusDisplayDe(String text) {
  if (_literal[text] case final de?) return de;
  for (final (pattern, de) in _patterns) {
    final m = pattern.firstMatch(text);
    if (m != null) return de(m);
  }
  return null;
}

const _literal = {
  // The figures of a workout, on its page and on the picture to share
  'Pace': 'Tempo',
  'Elevation': 'Höhenmeter',
  'Volume': 'Volumen',
  'Sets': 'Sätze',
  'Laps': 'Bahnen',
  // Body clock: the band the free-night mid-sleep falls into, and the part of
  // the day in "Der flachste Abschnitt liegt …"
  'early type': 'Frühtyp',
  'moderate early type': 'eher Frühtyp',
  'intermediate type': 'Normaltyp',
  'moderate evening type': 'eher Spättyp',
  'evening type': 'Spättyp',
  'the small hours': 'in den frühen Nachtstunden',
  'early morning': 'am frühen Morgen',
  'mid-morning': 'am Vormittag',
  'early afternoon': 'am frühen Nachmittag',
  'late afternoon': 'am späten Nachmittag',
  'evening': 'am Abend',
  'late evening': 'am späten Abend',
  'Breathing': 'Atmung',
  // The unit of the interval chart, a sensor of a kind the app does not know
  'seconds': 'Sekunden',
  'Unrecognised sensor': 'Unbekannter Sensor',
  // A chart with nothing in it
  'No data yet': 'Noch keine Daten',
  // Medication without a dose
  'As directed': 'Wie verordnet',
  // Saving a workout, reviewing a detected one
  'The end time has to be after the start time.':
      'Das Ende muss nach dem Beginn liegen.',
  'A workout has to be at least a minute.':
      'Ein Training muss mindestens eine Minute dauern.',
  "That's longer than 24 hours — check the date.":
      'Das sind mehr als 24 Stunden. Prüfe das Datum.',
  "That window hasn't happened yet.":
      'Dieser Zeitraum liegt noch in der Zukunft.',
  'That overlaps a workout already in your log.':
      'Das überschneidet sich mit einem bereits eingetragenen Training.',
  'The heart rate behind this workout is no longer stored, so moving its times would erase its strain and calories.':
      'Die Herzfrequenz zu diesem Training ist nicht mehr gespeichert. Mit '
          'neuen Zeiten gingen Belastung und Kalorien verloren.',
  'This suggestion is no longer available.':
      'Dieser Vorschlag ist nicht mehr verfügbar.',
  'This suggestion changed as more data arrived. Review its updated times and try again.':
      'Dieser Vorschlag hat sich durch neue Daten geändert. Prüfe die neuen '
          'Zeiten und versuche es noch einmal.',
  'The end time is in the future.': 'Das Ende liegt in der Zukunft.',
  'That overlaps sleep already in your history.':
      'Das überschneidet sich mit bereits erfasstem Schlaf.',
  'That overlaps sleep or a workout already in your history.':
      'Das überschneidet sich mit bereits erfasstem Schlaf oder Training.',
  'That overlaps your main sleep, which already counts that time.':
      'Das überschneidet sich mit deinem Nachtschlaf, der diese Zeit schon '
          'zählt.',
  'A nap must last between 5 minutes and 3 hours.':
      'Ein Nickerchen muss zwischen 5 Minuten und 3 Stunden dauern.',
  'Only workouts can be merged. Review these one at a time.':
      'Nur Trainings lassen sich zusammenführen. Prüfe diese einzeln.',
  'These workouts now overlap, so they cannot be merged. Review them one at a time.':
      'Diese Trainings überschneiden sich jetzt und lassen sich nicht '
          'zusammenführen. Prüfe sie einzeln.',
  'These workouts are now too far apart to merge.':
      'Diese Trainings liegen jetzt zu weit auseinander, um sie '
          'zusammenzuführen.',
  'Keep part of the first and last workouts inside these times to merge them.':
      'Lass einen Teil des ersten und letzten Trainings in diesem Zeitraum, '
          'um sie zusammenzuführen.',
  'That overlaps another pending workout. Trim the times to the workouts you are merging and try again.':
      'Das überschneidet sich mit einem anderen offenen Training. Kürze die '
          'Zeiten auf die Trainings, die du zusammenführst, und versuche es '
          'noch einmal.',
  'This workout is already saved with its first type. Change the type from the saved workout.':
      'Dieses Training ist bereits mit seiner ersten Art gespeichert. Ändere '
          'die Art im gespeicherten Training.',
  // Alarms, reminders, pairing
  'Connect to your strap first': 'Verbinde zuerst dein Band',
  'Pick a time that is still ahead':
      'Wähle eine Uhrzeit, die noch vor dir liegt',
  'Could not save the alarm':
      'Der Wecker konnte nicht gespeichert werden',
  'Could not save the change':
      'Die Änderung konnte nicht gespeichert werden',
  'Could not save the reminder':
      'Die Erinnerung konnte nicht gespeichert werden',
  'Alarm not set': 'Wecker nicht gestellt',
  'The band did not get the buzz command — try again':
      'Der Befehl zum Vibrieren kam nicht beim Band an. Versuche es noch '
          'einmal',
  "Couldn't reach your strap, so the alarm is still set":
      'Dein Band war nicht erreichbar, der Wecker ist also noch gestellt',
  "Couldn't clear the one-time alarms, try again":
      'Die einmaligen Wecker konnten nicht gelöscht werden. Versuche es noch '
          'einmal',
  'Could not clear the previous alarm.':
      'Der vorherige Wecker konnte nicht gelöscht werden.',
  'Could not record which band holds the alarm.':
      'Es konnte nicht gespeichert werden, auf welchem Band der Wecker liegt.',
  'Could not save the armed alarm.':
      'Der gestellte Wecker konnte nicht gespeichert werden.',
  'Pairing is already in progress.': 'Es wird bereits gekoppelt.',
  'There is no band to replace.': 'Es gibt kein Band, das ersetzt werden kann.',
  'The current pairing changed.': 'Die Kopplung hat sich inzwischen geändert.',
  'Forget the current band before pairing another.':
      'Entferne zuerst das aktuelle Band, bevor du ein anderes koppelst.',
  'Connection setup did not complete.':
      'Die Verbindung kam nicht vollständig zustande.',
  'That device is already paired as a sensor. Forget it there first.':
      'Dieses Gerät ist schon als Sensor gekoppelt. Entferne es dort zuerst.',
  'Pairing was cancelled.': 'Das Koppeln wurde abgebrochen.',
  'That band is already paired. Choose a different band to replace it.':
      'Dieses Band ist schon gekoppelt. Wähle ein anderes, um es zu ersetzen.',
  // Importing and restoring
  'a calculation is still running; nothing was deleted. Try again in a minute.':
      'Es läuft noch eine Berechnung, deshalb wurde nichts gelöscht. Versuche '
          'es in einer Minute noch einmal.',
  'not an OpenStrap backup': 'Das ist kein OpenStrap-Backup.',
  'unsupported key derivation':
      'Dieses Backup ist auf eine Weise verschlüsselt, die diese App nicht '
          'kennt.',
  'corrupt backup header': 'Der Anfang dieses Backups ist beschädigt.',
  'a backup needs a passphrase': 'Ein Backup braucht eine Passphrase.',
  'wrong passphrase, or this backup has been modified':
      'Falsche Passphrase, oder das Backup wurde verändert.',
  'The import was cancelled because app data was reset.':
      'Der Import wurde abgebrochen, weil die App-Daten zurückgesetzt wurden.',
  'The restore was cancelled because app data was reset.':
      'Die Wiederherstellung wurde abgebrochen, weil die App-Daten '
          'zurückgesetzt wurden.',
  'That file unpacked to something that is not an OpenStrap database.':
      'In dieser Datei steckt keine OpenStrap-Datenbank.',
  'This export is too large to unpack on this phone':
      'Dieser Export ist zu groß, um ihn auf diesem Smartphone zu entpacken',
  'This export could not be read':
      'Dieser Export konnte nicht gelesen werden',
  'This export is damaged': 'Dieser Export ist beschädigt',
  'Unterminated quoted field':
      'In dieser Datei fehlt ein schließendes Anführungszeichen.',
  'Empty file': 'Die Datei ist leer.',
  'Not a settings export': 'Das ist kein Export der Einstellungen.',
  'No settings in this file': 'In dieser Datei stehen keine Einstellungen.',
  'No CSV files were found to import.':
      'Es wurden keine CSV-Dateien zum Importieren gefunden.',
  'That archive holds no NOOP CSV export.':
      'In diesem Archiv ist kein CSV-Export von NOOP.',
  'That NOOP export has a header we recognise but no rows we could read — every row was empty or out of range.':
      'Die Kopfzeile dieses NOOP-Exports ist bekannt, aber keine Zeile war '
          'lesbar: Alle waren leer oder außerhalb des gültigen Bereichs.',
  // Connections
  'On': 'An',
  'AI': 'KI',
  'Not set up': 'Nicht eingerichtet',
  'Coach context': 'Wissen für den Coach',
  'Weather and air': 'Wetter und Luft',
  'Calendar': 'Kalender',
  'Home': 'Zuhause',
  'Stop sending automatically': 'Nicht mehr automatisch senden',
  'Send automatically': 'Automatisch senden',
  'Nothing to send yet.': 'Noch nichts zu senden.',
  'Sign-in expired. Tap to reconnect.':
      'Anmeldung abgelaufen. Zum Verbinden tippen.',
  'Connected. Automatic sending is off.':
      'Verbunden. Automatisches Senden ist aus.',
  'Weather needs location access. Allow it in the phone settings.':
      'Für das Wetter braucht die App den Standort. Erlaube ihn in den '
          'Handy-Einstellungen.',
  'Calendar access was refused. Allow it in the phone settings.':
      'Der Zugriff auf den Kalender wurde abgelehnt. Erlaube ihn in den '
          'Handy-Einstellungen.',
  'Lets the coach read your calendar and add events you approve':
      'Der Coach darf deinen Kalender lesen und Termine eintragen, denen du '
          'zustimmst',
  'Sunrise before your alarm, dim lights at wind-down':
      'Sonnenaufgang vor dem Wecker, gedimmtes Licht vor dem Schlafen',
  'Bridge linked. Pick a room.': 'Bridge verbunden. Wähle einen Raum.',
  'The bridge could not be reached, so a scheduled light change may still run once.':
      'Die Bridge war nicht erreichbar. Eine geplante Lichtänderung kann noch '
          'einmal ablaufen.',
  'Set. Lights rise before your next alarm and dim at wind-down.':
      'Eingestellt. Das Licht geht vor dem nächsten Wecker an und wird vor dem '
          'Schlafen gedimmt.',

  // Sending a workout
  'Send to intervals.icu': 'An intervals.icu senden',
  'Sending to intervals.icu...': 'Wird an intervals.icu gesendet …',
  'Sent to intervals.icu.': 'An intervals.icu gesendet.',
  'This workout has no heart rate or route left on the phone to send.':
      'Zu diesem Training ist auf dem Handy kein Puls und keine Strecke mehr '
          'da, die gesendet werden könnten.',
  'Location was off, or this activity was not recorded with GPS.':
      'Der Standort war aus, oder dieses Training wurde nicht mit GPS '
          'aufgezeichnet.',
  'Could not save the file. Try again.':
      'Die Datei konnte nicht gespeichert werden. Versuch es noch einmal.',
  'Could not send to intervals.icu. Check your connection and try again.':
      'Senden an intervals.icu hat nicht geklappt. Prüfe deine Verbindung und '
          'versuch es noch einmal.',

  // Calm breathing: before and after
  'Two quiet minutes either side, so there is a before and an after to compare. Nothing is said until about 12 sessions have both.':
      'Zwei ruhige Minuten davor und danach, damit sich vorher und nachher '
          'vergleichen lassen. Erst nach etwa 12 Übungen mit beidem gibt es '
          'eine Aussage.',
  'You knew you were doing it, and you also sat still for ten minutes — that on its own would do something, and this cannot tell the two apart. It is a few minutes either side, not a lasting change.':
      'Du wusstest, dass du übst, und du hast zehn Minuten still gesessen. '
          'Schon das allein bewirkt etwas, und beides lässt sich hier nicht '
          'trennen. Es geht um ein paar Minuten davor und danach, nicht um '
          'eine dauerhafte Veränderung.',

  // What intervals.icu, the sign-in and the Hue bridge answer
  'Sign-in was cancelled.': 'Die Anmeldung wurde abgebrochen.',
  'Sign-in timed out. Try again.':
      'Die Anmeldung hat zu lange gedauert. Versuch es noch einmal.',
  'Sign-in returned no code.': 'Die Anmeldung hat keinen Code geliefert.',
  'Could not open the browser.': 'Der Browser ließ sich nicht öffnen.',
  'intervals.icu sign-in returned no token.':
      'Die Anmeldung bei intervals.icu hat keinen Zugang geliefert.',
  'intervals.icu sign-in is not available yet. Use an API key.':
      'Die Anmeldung bei intervals.icu gibt es noch nicht. Nimm einen '
          'API-Schlüssel.',
  'Enter your athlete id and API key.':
      'Gib deine Athleten-ID und deinen API-Schlüssel ein.',
  'intervals.icu rejected that athlete id or API key.':
      'intervals.icu hat diese Athleten-ID oder den API-Schlüssel abgelehnt.',
  'intervals.icu did not answer. Try again in a moment.':
      'intervals.icu hat nicht geantwortet. Versuch es gleich noch einmal.',
  'intervals.icu no longer accepts the sign-in. Reconnect in Settings.':
      'intervals.icu nimmt die Anmeldung nicht mehr an. Verbinde es in den '
          'Einstellungen neu.',
  'Not signed in to intervals.icu.': 'Nicht bei intervals.icu angemeldet.',
  'Hue discovery is unavailable. Enter the bridge IP by hand.':
      'Die Suche nach der Bridge geht gerade nicht. Gib ihre IP-Adresse von '
          'Hand ein.',
  'Could not look up bridges. Enter the bridge IP by hand.':
      'Es konnte nicht nach Bridges gesucht werden. Gib die IP-Adresse von '
          'Hand ein.',
  'Press the round link button on the bridge, then try again.':
      'Drück den runden Knopf auf der Bridge und versuch es dann noch einmal.',
  'Hue link expired. Link the bridge again.':
      'Die Verbindung zu Hue ist abgelaufen. Verbinde die Bridge neu.',
  'Could not reach the Hue bridge. Are you on the same Wi-Fi?':
      'Die Hue-Bridge ist nicht erreichbar. Bist du im selben WLAN?',
  'The bridge did not accept the schedule.':
      'Die Bridge hat den Zeitplan nicht angenommen.',
  // Pairing a chest strap or another sensor (ble/hrs_link.dart)
  'That sensor did not answer. It may have gone back to sleep, or it may '
          'already be connected to another phone or app.':
      'Der Sensor hat nicht geantwortet. Vielleicht schläft er wieder, oder er '
          'ist schon mit einem anderen Handy oder einer anderen App verbunden.',
  'That sensor disconnected before it could be set up. Nothing was saved.':
      'Der Sensor hat die Verbindung getrennt, bevor er eingerichtet war. Es '
          'wurde nichts gespeichert.',
  'That device did not accept Bluetooth pairing. Nothing was saved.':
      'Das Gerät hat die Bluetooth-Kopplung nicht angenommen. Es wurde nichts '
          'gespeichert.',
  'That sensor could not be saved. Nothing was saved.':
      'Der Sensor ließ sich nicht speichern. Es wurde nichts gespeichert.',
};

final _patterns = <(RegExp, String Function(RegExpMatch))>[
  (RegExp(r'^(\d+) of 10$'), (m) => '${m[1]} von 10'),
  (
    RegExp(r'^That device answered, but it does not expose the .+ data this '
        r'needs(?: \(missing (.+)\))?\. Nothing was saved\.$'),
    (m) => 'Das Gerät hat geantwortet, liefert aber nicht die Daten, die '
        'dafür nötig sind${m[1] == null ? '' : ' (es fehlt: ${m[1]})'}. Es '
        'wurde nichts gespeichert.'
  ),
  (
    RegExp(r'^That device answered, but it is not a .+\. Nothing was saved\.$'),
    (m) => 'Das Gerät hat geantwortet, ist aber ein anderes als ausgewählt. '
        'Es wurde nichts gespeichert.'
  ),
  (
    RegExp(r'^This Polar sensor does not stream PPI over PMD; pair it as a '
        r'.+ instead\. Nothing was saved\.$'),
    (m) => 'Dieser Polar-Sensor sendet keine einzelnen Herzschläge. Kopple '
        'ihn stattdessen als Bluetooth-Herzfrequenzsensor. Es wurde nichts '
        'gespeichert.'
  ),
  (
    RegExp(r'^Analyzing(?:…| (\d+/\d+))$'),
    (m) => m[1] == null ? 'Wertet aus …' : 'Wertet aus ${m[1]}'
  ),
  (
    RegExp(r'^Measured on (\d+) sessions? so far\. About (\d+) more before '
        r'there is enough to compare\.$'),
    (m) => 'Bisher an ${m[1]} ${m[1] == '1' ? 'Übung' : 'Übungen'} gemessen. '
        'Für einen Vergleich fehlen noch etwa ${m[2]}.'
  ),
  (
    RegExp(r'^No detectable change across (\d+) sessions\. Your resting '
        r'variability afterwards looks like it did before\.$'),
    (m) => 'Über ${m[1]} Übungen ist keine Veränderung zu erkennen. Deine HRV '
        'in Ruhe sieht danach aus wie davor.'
  ),
  (
    RegExp(r'^After your sessions, your resting variability is usually '
        r'(higher|lower) for a few minutes\. Across (\d+) sessions\.$'),
    (m) => 'Nach deinen Übungen ist deine HRV in Ruhe meist für ein paar '
        'Minuten ${m[1] == 'higher' ? 'höher' : 'niedriger'}. Gemessen an '
        '${m[2]} Übungen.'
  ),
  (
    RegExp(r'^Sent (\d+) days to intervals\.icu\.$'),
    (m) => '${_days(m[1]!)} an intervals.icu gesendet.'
  ),
  (
    RegExp(r'^intervals\.icu connected\. Sent (\d+) days\.$'),
    (m) => 'intervals.icu verbunden. ${_days(m[1]!)} gesendet.'
  ),
  (
    RegExp(r'^(.+) follows your alarm and wind-down$'),
    (m) => '${m[1]} folgt deinem Wecker und der Schlafenszeit'
  ),
  (
    RegExp(r'^Lets the coach check weather, air quality and pollen, and adds a '
        r'heat note to outdoor workouts\. (.+)$'),
    (m) => 'Der Coach darf Wetter, Luftqualität und Pollen abfragen, und '
        'Workouts im Freien bekommen einen Hinweis auf Hitze. ${m[1]}'
  ),
  (
    RegExp(r'^Saved\. On Strava, tap Choose file and pick (.+)\.$'),
    (m) => 'Gespeichert. Tippe bei Strava auf „Datei auswählen“ und nimm '
        '${m[1]}.'
  ),
  (
    RegExp(r'^Saved ([^ ]+\.gpx)\.$'),
    (m) => '${m[1]} gespeichert.'
  ),
  (
    RegExp(r'^intervals\.icu error (\d+)\.$'),
    (m) => 'intervals.icu meldet Fehler ${m[1]}.'
  ),
  (
    RegExp(r'^intervals\.icu sign-in failed \((\d+)\)\.$'),
    (m) => 'Die Anmeldung bei intervals.icu ist fehlgeschlagen (${m[1]}).'
  ),
  (
    RegExp(r'^intervals\.icu (wellness push|upload) failed \((\d+)\)\.$'),
    (m) => 'Senden an intervals.icu ist fehlgeschlagen (${m[2]}).'
  ),
  (
    RegExp(r'^Could not reach the bridge at (.+)\. Check the address and that '
        r'you are on the same Wi-Fi\.$'),
    (m) => 'Die Bridge unter ${m[1]} ist nicht erreichbar. Prüfe die Adresse '
        'und ob du im selben WLAN bist.'
  ),
  (
    RegExp(r'^Sign-in failed: (.+)$'),
    (m) => 'Die Anmeldung ist fehlgeschlagen: ${m[1]}'
  ),
  (
    RegExp(r'^The bridge refused to link: (.+)$'),
    (m) => 'Die Bridge hat die Verbindung abgelehnt: ${m[1]}'
  ),
  (
    RegExp(r'^Hue bridge error: (.+)$'),
    (m) => 'Fehler der Hue-Bridge: ${m[1]}'
  ),
  // Importing and restoring
  (
    RegExp(r'^this backup was written by a newer version of the app '
        r'\(format (\d+)\)$'),
    (m) => 'Dieses Backup stammt aus einer neueren Version der App '
        '(Format ${m[1]}).'
  ),
  (
    RegExp(r'^This export could not be read \((.+)\)$', dotAll: true),
    (m) => 'Dieser Export konnte nicht gelesen werden (${m[1]})'
  ),
  (
    RegExp(r'^Line (\d+) has more than three cells \(a value with a comma '
        r'needs quotes\)$'),
    (m) => 'Zeile ${m[1]} hat mehr als drei Felder (ein Wert mit Komma '
        'braucht Anführungszeichen)'
  ),
  (
    RegExp(r'^Line (\d+) is not a complete setting$'),
    (m) => 'Zeile ${m[1]} ist keine vollständige Einstellung'
  ),
  (
    RegExp(r'^Could not check available storage for “(.+)”, so unpacking '),
    (m) => 'Der freie Speicher für „${m[1]}“ ließ sich nicht ermitteln, '
        'deshalb endete das Entpacken an der Sicherheitsgrenze von 2 GiB. '
        'Versuche es noch einmal oder entpacke die Datei auf einem anderen '
        'Gerät und importiere sie unkomprimiert.'
  ),
  (
    RegExp(r'^Not enough free storage to unpack “(.+)” safely\.'),
    (m) => 'Der Speicher reicht nicht, um „${m[1]}“ sicher zu entpacken. '
        'Schaffe Platz auf diesem Gerät und versuche es noch einmal. Das '
        'Wiederherstellen braucht zusätzlich Platz für die Datenbank und '
        'temporäre Dateien.'
  ),
  (
    RegExp(r'^“(.+)” is incomplete or damaged — '),
    (m) => '„${m[1]}“ ist unvollständig oder beschädigt: Der Inhalt passt '
        'nicht zur Prüfsumme in der Datei. Kommt sie aus einem Cloud-Ordner, '
        'warte, bis sie ganz geladen ist, oder exportiere sie noch einmal.'
  ),
  (
    RegExp(r'^“(.+)” does not hold what it says it does — '),
    (m) => 'Der Inhalt von „${m[1]}“ passt nicht zur Prüfsumme des Archivs. '
        'Die Datei ist wahrscheinlich beschädigt. Exportiere sie noch einmal.'
  ),
  (
    RegExp(r'^Could not read “(.+)” as a gzip archive: (.+)$', dotAll: true),
    (m) => '„${m[1]}“ ließ sich nicht als gzip-Archiv lesen: ${m[2]}'
  ),
  (
    RegExp(r'^Could not read “(.+)” as an archive: (.+)$', dotAll: true),
    (m) => '„${m[1]}“ ließ sich nicht als Archiv lesen: ${m[2]}'
  ),
  (
    RegExp(r'^“(.+)” unpacks to ([\d.]+) GB, which is not something we can '
        r'import\.$'),
    (m) => '„${m[1]}“ ist entpackt ${_comma(m[2]!)} GB groß. Das kann die App '
        'nicht importieren.'
  ),
  (
    RegExp(r'^“(.+)” unpacks to more than ([\d.]+) GB of CSV, which is not '
        r'something we can import\.$'),
    (m) => '„${m[1]}“ enthält mehr als ${_comma(m[2]!)} GB CSV. Das kann die '
        'App nicht importieren.'
  ),
  (
    RegExp(r'^Unpacking that backup stopped at (\d+) MB of (\d+) MB — '),
    (m) => 'Das Entpacken hörte bei ${m[1]} MB von ${m[2]} MB auf. '
        'Wahrscheinlich ist der Speicher voll. Schaffe Platz und versuche es '
        'noch einmal.'
  ),
  (
    RegExp(r'^“(.+)” is a database file, not an? (\w+) CSV export\.$'),
    (m) => '„${m[1]}“ ist eine Datenbank und kein CSV-Export von ${m[2]}.'
  ),
  (
    RegExp(r'^“(.+)” unpacks to something that is not an? (\w+) CSV '
        r'export\.$'),
    (m) => 'In „${m[1]}“ steckt kein CSV-Export von ${m[2]}.'
  ),
  (
    RegExp(r'^“(.+)” is saved as UTF-16 text\.'),
    (m) => '„${m[1]}“ ist als UTF-16-Text gespeichert. Speichere die Datei '
        'als UTF-8-CSV und importiere sie noch einmal.'
  ),
  (
    RegExp(r'^“(.+)” is not a text file, so there is nothing to read as an? '
        r'(\w+) CSV export\.$'),
    (m) => '„${m[1]}“ ist keine Textdatei und damit kein CSV-Export von '
        '${m[2]}.'
  ),
  (
    RegExp(r'^“(.+)” holds (\d+) entries, which is far more than any (\w+) '
        r'export'),
    (m) => '„${m[1]}“ enthält ${m[2]} Einträge, weit mehr als ein Export von '
        '${m[3]}. Die Datei wird deshalb nicht entpackt.'
  ),
  (
    RegExp(r'^“(.+)” is an archive with no CSV files inside .*Pick the (\w+) '
        r'CSV export instead\.$'),
    (m) => 'Im Archiv „${m[1]}“ sind keine CSV-Dateien. Wähle stattdessen '
        'den CSV-Export von ${m[2]}.'
  ),
  (
    RegExp(r'^None of those files look like a WHOOP export\..*?'
        r'(?: Columns found: (.+)\.)?$', dotAll: true),
    (m) => 'Keine dieser Dateien sieht nach einem WHOOP-Export aus. Erkannt '
        'werden die englischen und französischen Spaltennamen. Ist dein '
        'Export in einer anderen Sprache, stelle WHOOP auf Englisch und lade '
        'ihn neu herunter.${m[1] == null ? '' : ' Gefundene Spalten: ${m[1]}.'}'
  ),
  (
    RegExp(r'^That archive holds (\d+) CSV files \((.+)…\)\.'),
    (m) => 'In diesem Archiv sind ${m[1]} CSV-Dateien (${m[2]}…). Importiere '
        'die CSV mit den Rohdaten der Sensoren einzeln, damit nichts '
        'unbemerkt fehlt.'
  ),
  (
    RegExp(r'^That file does not look like a NOOP raw-sensor export: '),
    (m) => 'Diese Datei sieht nicht nach einem Export der Sensor-Rohdaten aus '
        'NOOP aus. Nimm in NOOP „Export → raw sensor CSV“ oder importiere '
        'ein .noopbak-Backup.'
  ),
];

String _days(String n) => n == '1' ? '1 Tag' : '$n Tage';

String _comma(String n) => n.replaceFirst('.', ',');
