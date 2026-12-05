package wtf.openstrap.openstrap_edge

import android.app.AlarmManager
import android.app.PendingIntent
import android.app.StatusBarManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import android.os.Build
import android.os.PowerManager
import android.service.quicksettings.TileService
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.text.DateFormat
import java.util.Date
import kotlin.random.Random

/**
 * Band timers and routines (Edge+).
 *
 * A routine is a name, a list of moments counted from its start ("5 and 11
 * minutes") and how hard the band buzzes at each. A running routine — or a
 * one-off timer — is a RUN: the absolute instants still to come.
 *
 * Everything lives here, natively, in its own SharedPreferences file, because
 * the Quick Settings tiles and the home-screen shortcuts start and stop
 * routines with no Dart running. Dart edits the routines and shows the runs
 * through [CHANNEL]; the file is the single source of truth.
 *
 * Firing: ONE exact AlarmManager alarm (setExactAndAllowWhileIdle, so it
 * fires in Doze) for the earliest instant of all runs. When it goes off,
 * every instant that is due is consumed, the strongest buzz among them is
 * queued for Dart (persisted first, like the Tasker buzz), and the alarm is
 * re-armed for the next instant. Dart sends the buzz over the live band link.
 * No band connection within [STALE_MS] = no buzz; nothing is shown on the
 * phone (the user asked for that). Timers buzz through Do Not Disturb: the
 * user set them on purpose, like an alarm.
 */
object BandTimers {
    private const val TAG = "BandTimers"
    const val CHANNEL = "openstrap/band_timer"
    const val ACTION_FIRE = "wtf.openstrap.openstrap_edge.BAND_TIMER_FIRE"
    const val ACTION_TOGGLE = "wtf.openstrap.openstrap_edge.BAND_TIMER_TOGGLE"
    const val EXTRA_ROUTINE = "routine"

    private const val PREFS = "openstrap_band_timer"
    private const val KEY_ROUTINES = "routines"
    private const val KEY_RUNS = "runs"
    private const val KEY_TILES = "tiles"
    private const val KEY_PENDING_STRENGTH = "pending_strength"
    private const val KEY_PENDING_AT = "pending_at"

    private const val REQUEST_CODE = 0x7B71

    /** An instant counts as due this much early (alarm delivery jitter). */
    private const val DUE_SLACK_MS = 1_500L

    /**
     * An instant whose alarm lands later than this (phone was off, alarm
     * held back) is dropped without a buzz: a buzz minutes late reads as
     * random. Dart uses the same age for the queued buzz.
     */
    const val STALE_MS = 2 * 60_000L

    /** How long the CPU is held awake for Dart to reach the band. */
    private const val WAKE_MS = 30_000L

    /** Number of Quick Settings tile slots declared in the manifest. */
    const val SLOTS = 3

    /** The launcher shows at most four shortcuts on a long press. */
    private const val MAX_DYNAMIC_SHORTCUTS = 4

    const val SHORT = "short"
    const val DOUBLE = "double"
    const val ALARM = "alarm"

    data class Routine(
        val id: String,
        val name: String,
        val steps: List<Int>,
        val strength: String,
    )

    data class Run(
        val id: String,
        val routine: String,
        val name: String,
        val strength: String,
        val started: Long,
        val total: Int,
        val at: List<Long>,
    )

    private var wake: PowerManager.WakeLock? = null

    // ── storage ────────────────────────────────────────────────────────────

    private fun prefs(ctx: Context) =
        ctx.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun strengthOf(s: String?): String =
        if (s == DOUBLE || s == ALARM) s else SHORT

    private fun rank(s: String): Int = when (s) {
        ALARM -> 2
        DOUBLE -> 1
        else -> 0
    }

    @Synchronized
    fun routines(ctx: Context): List<Routine> {
        val raw = prefs(ctx).getString(KEY_ROUTINES, "[]") ?: "[]"
        return try {
            val arr = JSONArray(raw)
            (0 until arr.length()).mapNotNull { i ->
                val o = arr.optJSONObject(i) ?: return@mapNotNull null
                val id = o.optString("id")
                if (id.isEmpty()) return@mapNotNull null
                val stepsArr = o.optJSONArray("steps") ?: JSONArray()
                val steps = (0 until stepsArr.length())
                    .map { stepsArr.optInt(it) }
                    .filter { it > 0 }
                    .distinct()
                    .sorted()
                Routine(id, o.optString("name"), steps, strengthOf(o.optString("strength")))
            }
        } catch (e: Exception) {
            Log.w(TAG, "routines unreadable: $e")
            emptyList()
        }
    }

    private fun routineJson(r: Routine) = JSONObject()
        .put("id", r.id)
        .put("name", r.name)
        .put("steps", JSONArray(r.steps))
        .put("strength", r.strength)

    private fun saveRoutines(ctx: Context, list: List<Routine>) {
        val arr = JSONArray()
        list.forEach { arr.put(routineJson(it)) }
        prefs(ctx).edit().putString(KEY_ROUTINES, arr.toString()).commit()
    }

    @Synchronized
    fun runs(ctx: Context): List<Run> {
        val raw = prefs(ctx).getString(KEY_RUNS, "[]") ?: "[]"
        return try {
            val arr = JSONArray(raw)
            (0 until arr.length()).mapNotNull { i ->
                val o = arr.optJSONObject(i) ?: return@mapNotNull null
                val atArr = o.optJSONArray("at") ?: JSONArray()
                val at = (0 until atArr.length()).map { atArr.optLong(it) }.sorted()
                if (at.isEmpty()) return@mapNotNull null
                Run(
                    id = o.optString("id"),
                    routine = o.optString("routine"),
                    name = o.optString("name"),
                    strength = strengthOf(o.optString("strength")),
                    started = o.optLong("started"),
                    total = o.optInt("total", at.size),
                    at = at,
                )
            }
        } catch (e: Exception) {
            Log.w(TAG, "runs unreadable: $e")
            emptyList()
        }
    }

    private fun runJson(r: Run) = JSONObject()
        .put("id", r.id)
        .put("routine", r.routine)
        .put("name", r.name)
        .put("strength", r.strength)
        .put("started", r.started)
        .put("total", r.total)
        .put("at", JSONArray(r.at))

    private fun saveRuns(ctx: Context, list: List<Run>) {
        val arr = JSONArray()
        list.forEach { arr.put(runJson(it)) }
        prefs(ctx).edit().putString(KEY_RUNS, arr.toString()).commit()
    }

    /** Slot (1..[SLOTS]) → routine id. */
    @Synchronized
    fun tiles(ctx: Context): Map<Int, String> {
        val raw = prefs(ctx).getString(KEY_TILES, "{}") ?: "{}"
        return try {
            val o = JSONObject(raw)
            (1..SLOTS).mapNotNull { slot ->
                val id = o.optString(slot.toString())
                if (id.isEmpty()) null else slot to id
            }.toMap()
        } catch (e: Exception) {
            emptyMap()
        }
    }

    private fun saveTiles(ctx: Context, map: Map<Int, String>) {
        val o = JSONObject()
        map.forEach { (slot, id) -> o.put(slot.toString(), id) }
        prefs(ctx).edit().putString(KEY_TILES, o.toString()).commit()
    }

    fun routine(ctx: Context, id: String): Routine? = routines(ctx).firstOrNull { it.id == id }

    fun tileRoutine(ctx: Context, slot: Int): Routine? =
        tiles(ctx)[slot]?.let { routine(ctx, it) }

    fun runOf(ctx: Context, routineId: String): Run? =
        runs(ctx).firstOrNull { it.routine == routineId }

    // ── editing (from Dart) ────────────────────────────────────────────────

    @Synchronized
    fun saveRoutine(ctx: Context, r: Routine) {
        val list = routines(ctx).toMutableList()
        val i = list.indexOfFirst { it.id == r.id }
        if (i >= 0) list[i] = r else list += r
        saveRoutines(ctx, list)
        updateShortcuts(ctx)
        afterChange(ctx)
    }

    @Synchronized
    fun deleteRoutine(ctx: Context, id: String) {
        saveRoutines(ctx, routines(ctx).filter { it.id != id })
        saveTiles(ctx, tiles(ctx).filterValues { it != id })
        val runs = runs(ctx).filter { it.routine != id }
        saveRuns(ctx, runs)
        reschedule(ctx, runs)
        disableShortcut(ctx, id)
        updateShortcuts(ctx)
        afterChange(ctx)
    }

    @Synchronized
    fun assignTile(ctx: Context, slot: Int, routineId: String?) {
        if (slot !in 1..SLOTS) return
        val map = tiles(ctx).toMutableMap()
        // One routine, one tile: moving it frees its old slot.
        if (routineId != null) map.entries.removeAll { it.value == routineId }
        if (routineId == null) map.remove(slot) else map[slot] = routineId
        saveTiles(ctx, map)
        afterChange(ctx)
    }

    // ── running ────────────────────────────────────────────────────────────

    /**
     * Start [steps] (seconds from now). A routine that is already running is
     * started over, not doubled.
     */
    @Synchronized
    fun start(
        ctx: Context,
        routineId: String?,
        name: String,
        steps: List<Int>,
        strength: String,
    ): Run? {
        val clean = steps.filter { it > 0 }.distinct().sorted()
        if (clean.isEmpty()) return null
        val now = System.currentTimeMillis()
        val run = Run(
            id = "$now-${Random.nextInt(1 shl 20)}",
            routine = routineId ?: "",
            name = name,
            strength = strengthOf(strength),
            started = now,
            total = clean.size,
            at = clean.map { now + it * 1000L },
        )
        val others = runs(ctx).filter { routineId == null || it.routine != routineId }
        val next = others + run
        saveRuns(ctx, next)
        reschedule(ctx, next)
        afterChange(ctx)
        Log.i(TAG, "started '${run.name}' (${clean.size} step(s), ${run.strength})")
        return run
    }

    fun startRoutine(ctx: Context, routineId: String): Run? {
        val r = routine(ctx, routineId) ?: return null
        return start(ctx, r.id, r.name, r.steps, r.strength)
    }

    @Synchronized
    fun stop(ctx: Context, runId: String) {
        val next = runs(ctx).filter { it.id != runId }
        saveRuns(ctx, next)
        reschedule(ctx, next)
        afterChange(ctx)
    }

    @Synchronized
    fun stopRoutine(ctx: Context, routineId: String) {
        val next = runs(ctx).filter { it.routine != routineId }
        saveRuns(ctx, next)
        reschedule(ctx, next)
        afterChange(ctx)
    }

    /**
     * Start the routine, or stop it when it is running — the tile and the
     * home-screen shortcut. Returns the line to show as a toast.
     */
    fun toggleRoutine(ctx: Context, routineId: String): String {
        val german = isGerman(ctx)
        val r = routine(ctx, routineId)
            ?: return if (german) "Diese Routine gibt es nicht mehr" else "This routine no longer exists"
        if (runOf(ctx, r.id) != null) {
            stopRoutine(ctx, r.id)
            return if (german) "${r.name} gestoppt" else "${r.name} stopped"
        }
        val run = startRoutine(ctx, r.id)
            ?: return if (german) "${r.name}: keine Zeitpunkte" else "${r.name}: no moments set"
        val times = run.at.joinToString(", ") { clock(it) }
        return if (german) "${r.name} läuft – Band vibriert um $times" else "${r.name} running — band buzzes at $times"
    }

    // ── the alarm ──────────────────────────────────────────────────────────

    private fun firePendingIntent(ctx: Context): PendingIntent {
        val intent = Intent(ctx, BandTimerReceiver::class.java).setAction(ACTION_FIRE)
        return PendingIntent.getBroadcast(
            ctx,
            REQUEST_CODE,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun reschedule(ctx: Context, runs: List<Run>) {
        val app = ctx.applicationContext
        val am = app.getSystemService(AlarmManager::class.java) ?: return
        val pi = firePendingIntent(app)
        val next = runs.flatMap { it.at }.minOrNull()
        if (next == null) {
            am.cancel(pi)
            return
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !am.canScheduleExactAlarms()) {
                // Without the exact-alarm grant the buzz may come a few
                // minutes late — better than not at all.
                am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next, pi)
                Log.w(TAG, "exact alarms not allowed — armed inexact for $next")
            } else {
                am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next, pi)
            }
        } catch (e: SecurityException) {
            am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next, pi)
            Log.w(TAG, "exact alarm refused ($e) — armed inexact for $next")
        }
    }

    /** Re-arm from the stored runs (boot, app update, app start). */
    @Synchronized
    fun restore(ctx: Context) {
        val now = System.currentTimeMillis()
        // Instants that passed while the phone was off are gone for good.
        val runs = runs(ctx).mapNotNull { r ->
            val rest = r.at.filter { it > now - STALE_MS }
            if (rest.isEmpty()) null else r.copy(at = rest)
        }
        saveRuns(ctx, runs)
        reschedule(ctx, runs)
        if (runs.any { r -> r.at.any { it <= now + DUE_SLACK_MS } }) onAlarm(ctx)
        updateShortcuts(ctx)
        refreshTiles(ctx)
    }

    /** The alarm went off: consume what is due, queue one buzz, re-arm. */
    @Synchronized
    fun onAlarm(ctx: Context) {
        val now = System.currentTimeMillis()
        var strongest: String? = null
        val kept = mutableListOf<Run>()
        for (r in runs(ctx)) {
            val due = r.at.filter { it <= now + DUE_SLACK_MS }
            if (due.any { now - it <= STALE_MS }) {
                strongest = if (strongest == null || rank(r.strength) > rank(strongest!!)) {
                    r.strength
                } else {
                    strongest
                }
            }
            val rest = r.at.filter { it > now + DUE_SLACK_MS }
            if (rest.isNotEmpty()) kept += r.copy(at = rest)
        }
        saveRuns(ctx, kept)
        reschedule(ctx, kept)
        strongest?.let { queueBuzz(ctx, it, now) }
        afterChange(ctx)
    }

    private fun queueBuzz(ctx: Context, strength: String, atMs: Long) {
        // Persist first: a just-created engine may not have its handler yet,
        // and the service start below may be refused. Dart clears it once the
        // buzz reached the band, and drops it when older than STALE_MS.
        prefs(ctx).edit()
            .putString(KEY_PENDING_STRENGTH, strength)
            .putLong(KEY_PENDING_AT, atMs)
            .commit()
        holdWake(ctx)
        val engine = FlutterEngineCache.getInstance().get(EdgeApplication.ENGINE_ID)
        if (engine != null) {
            try {
                MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
                    .invokeMethod("fire", null)
            } catch (e: Exception) {
                Log.w(TAG, "could not nudge Dart: $e")
            }
            return
        }
        if (!KeepAliveWorker.hasPairedDevice(ctx)) {
            Log.i(TAG, "no paired band — buzz dropped")
            return
        }
        Log.i(TAG, "engine dead, starting the service to deliver the buzz")
        EdgeTrackingService.startFromBackground(ctx, TAG)
    }

    private fun holdWake(ctx: Context) {
        try {
            val pm = ctx.applicationContext.getSystemService(PowerManager::class.java) ?: return
            val w = wake ?: pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "edgeplus:bandtimer")
                .also {
                    it.setReferenceCounted(false)
                    wake = it
                }
            w.acquire(WAKE_MS)
        } catch (e: Exception) {
            Log.w(TAG, "wake lock: $e")
        }
    }

    private fun releaseWake() {
        try {
            wake?.let { if (it.isHeld) it.release() }
        } catch (_: Exception) {
        }
    }

    // ── tiles, shortcuts, Dart nudge ───────────────────────────────────────

    fun tileClass(slot: Int): Class<out TileService> = when (slot) {
        1 -> BandTimerTile1Service::class.java
        2 -> BandTimerTile2Service::class.java
        else -> BandTimerTile3Service::class.java
    }

    private fun refreshTiles(ctx: Context) {
        val app = ctx.applicationContext
        for (slot in 1..SLOTS) {
            try {
                TileService.requestListeningState(app, ComponentName(app, tileClass(slot)))
            } catch (_: Exception) {
                // Not added to Quick Settings — nothing to refresh.
            }
        }
    }

    private fun afterChange(ctx: Context) {
        refreshTiles(ctx)
        val engine = FlutterEngineCache.getInstance().get(EdgeApplication.ENGINE_ID) ?: return
        try {
            MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
                .invokeMethod("changed", null)
        } catch (_: Exception) {
        }
    }

    private fun shortcutId(routineId: String) = "band_timer_$routineId"

    private fun shortcutInfo(ctx: Context, r: Routine): ShortcutInfo {
        val intent = Intent(ctx, BandTimerShortcutActivity::class.java)
            .setAction(ACTION_TOGGLE)
            .putExtra(EXTRA_ROUTINE, r.id)
        val label = r.name.ifBlank { "Timer" }
        return ShortcutInfo.Builder(ctx, shortcutId(r.id))
            .setShortLabel(label.take(24))
            .setLongLabel(label.take(48))
            .setIcon(Icon.createWithResource(ctx, R.drawable.ic_shortcut_timer))
            .setIntent(intent)
            .build()
    }

    /** Long-press on the app icon lists the first routines; pinned ones follow renames. */
    private fun updateShortcuts(ctx: Context) {
        val app = ctx.applicationContext
        try {
            val sm = app.getSystemService(ShortcutManager::class.java) ?: return
            val list = routines(app)
            val infos = list.map { shortcutInfo(app, it) }
            sm.setDynamicShortcuts(infos.take(MAX_DYNAMIC_SHORTCUTS))
            val pinned = sm.pinnedShortcuts.map { it.id }.toSet()
            val update = infos.filter { it.id in pinned }
            if (update.isNotEmpty()) {
                sm.enableShortcuts(update.map { it.id })
                sm.updateShortcuts(update)
            }
        } catch (e: Exception) {
            Log.w(TAG, "shortcuts: $e")
        }
    }

    private fun disableShortcut(ctx: Context, routineId: String) {
        try {
            val sm = ctx.applicationContext.getSystemService(ShortcutManager::class.java) ?: return
            val msg = if (isGerman(ctx)) "Routine gelöscht" else "Routine deleted"
            sm.disableShortcuts(listOf(shortcutId(routineId)), msg)
        } catch (_: Exception) {
        }
    }

    private fun pinShortcut(ctx: Context, routineId: String): Boolean {
        val r = routine(ctx, routineId) ?: return false
        return try {
            val sm = ctx.getSystemService(ShortcutManager::class.java) ?: return false
            if (!sm.isRequestPinShortcutSupported) return false
            sm.requestPinShortcut(shortcutInfo(ctx, r), null)
        } catch (e: Exception) {
            Log.w(TAG, "pin shortcut: $e")
            false
        }
    }

    /**
     * Android 13+: the system's own "Add tile?" dialog. Result codes are
     * StatusBarManager's (2 added, 1 already there, 0 declined, <0 error);
     * -100 = not available on this Android.
     */
    private fun requestAddTile(ctx: Context, slot: Int, label: String, done: (Int) -> Unit) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU || slot !in 1..SLOTS) {
            done(-100)
            return
        }
        try {
            val sbm = ctx.getSystemService(StatusBarManager::class.java)
            if (sbm == null) {
                done(-100)
                return
            }
            sbm.requestAddTileService(
                ComponentName(ctx, tileClass(slot)),
                label.ifBlank { "Timer" },
                Icon.createWithResource(ctx, R.drawable.ic_tile_timer),
                ctx.mainExecutor,
            ) { code -> done(code) }
        } catch (e: Exception) {
            Log.w(TAG, "add tile: $e")
            done(-101)
        }
    }

    fun isGerman(ctx: Context): Boolean =
        ctx.resources.configuration.locales[0].language == "de"

    fun clock(ms: Long): String =
        DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(ms))

    // ── channel ────────────────────────────────────────────────────────────

    private fun stepsArg(raw: Any?): List<Int> =
        (raw as? List<*>)?.mapNotNull { (it as? Number)?.toInt() } ?: emptyList()

    private fun stateMap(ctx: Context): Map<String, Any> = mapOf(
        "routines" to routines(ctx).map {
            mapOf("id" to it.id, "name" to it.name, "steps" to it.steps, "strength" to it.strength)
        },
        "runs" to runs(ctx).map {
            mapOf(
                "id" to it.id,
                "routine" to it.routine,
                "name" to it.name,
                "strength" to it.strength,
                "started" to it.started,
                "total" to it.total,
                "at" to it.at,
            )
        },
        "tiles" to tiles(ctx).mapKeys { it.key.toString() },
        "canAddTile" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU),
        "canPin" to try {
            ctx.getSystemService(ShortcutManager::class.java)?.isRequestPinShortcutSupported == true
        } catch (_: Exception) {
            false
        },
    )

    /** Dart side: lib/state/band_timers.dart. */
    fun register(engine: FlutterEngine, context: Context) {
        val app = context.applicationContext
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "state" -> result.success(stateMap(app))
                        "restore" -> {
                            restore(app)
                            result.success(null)
                        }
                        "saveRoutine" -> {
                            val id = call.argument<String>("id")
                            if (id.isNullOrEmpty()) {
                                result.success(false)
                            } else {
                                saveRoutine(
                                    app,
                                    Routine(
                                        id,
                                        call.argument<String>("name").orEmpty(),
                                        stepsArg(call.argument<Any>("steps")),
                                        strengthOf(call.argument<String>("strength")),
                                    ),
                                )
                                result.success(true)
                            }
                        }
                        "deleteRoutine" -> {
                            call.argument<String>("id")?.let { deleteRoutine(app, it) }
                            result.success(null)
                        }
                        "startRoutine" -> {
                            val id = call.argument<String>("id")
                            result.success(id?.let { startRoutine(app, it) } != null)
                        }
                        "start" -> {
                            val run = start(
                                app,
                                null,
                                call.argument<String>("name").orEmpty(),
                                stepsArg(call.argument<Any>("steps")),
                                strengthOf(call.argument<String>("strength")),
                            )
                            result.success(run != null)
                        }
                        "stop" -> {
                            call.argument<String>("id")?.let { stop(app, it) }
                            result.success(null)
                        }
                        "assignTile" -> {
                            val slot = call.argument<Number>("slot")?.toInt() ?: 0
                            assignTile(app, slot, call.argument<String>("routine"))
                            result.success(null)
                        }
                        "requestAddTile" -> {
                            val slot = call.argument<Number>("slot")?.toInt() ?: 0
                            requestAddTile(app, slot, call.argument<String>("label").orEmpty()) {
                                result.success(it)
                            }
                        }
                        "pinShortcut" -> {
                            val id = call.argument<String>("id")
                            result.success(id != null && pinShortcut(app, id))
                        }
                        "peekPending" -> {
                            val p = prefs(app)
                            val at = p.getLong(KEY_PENDING_AT, 0L)
                            val s = p.getString(KEY_PENDING_STRENGTH, null)
                            result.success(
                                if (at == 0L || s == null) null
                                else mapOf("strength" to s, "atMs" to at),
                            )
                        }
                        "clearPending" -> {
                            val at = call.argument<Number>("atMs")?.toLong()
                            val p = prefs(app)
                            // Compare-and-clear: a newer buzz queued while this
                            // one was being sent stays queued.
                            if (at == null || p.getLong(KEY_PENDING_AT, 0L) == at) {
                                p.edit().remove(KEY_PENDING_AT).remove(KEY_PENDING_STRENGTH).commit()
                            }
                            result.success(null)
                        }
                        "handled" -> {
                            releaseWake()
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    Log.w(TAG, "${call.method} failed: $e")
                    result.error("band_timer", e.toString(), null)
                }
            }
    }
}
