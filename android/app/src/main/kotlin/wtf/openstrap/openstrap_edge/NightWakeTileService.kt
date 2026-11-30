package wtf.openstrap.openstrap_edge

import android.content.Context
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import android.util.Log
import android.widget.Toast
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel
import java.text.DateFormat
import java.util.Date

/**
 * Quick Settings tile: "Awake in the night".
 *
 * A toggle with no screen to unlock: tap when you wake up in the night (tile
 * turns on, "awake since 03:12"), tap again when you lie down to sleep (tile
 * turns off). Each tap is a mark, stored natively with commit() so it
 * survives a dead engine; Dart (lib/sync/bedtime_marks.dart) pairs the marks
 * into wake spans and the night's analysis counts them (lib/data/night_log.dart).
 *
 * An "awake" left open for more than [STALE_MS] is treated as closed — you
 * got up for the day and never tapped back — so the next tap starts a new
 * awakening instead of ending one from yesterday.
 */
class NightWakeTileService : TileService() {

    override fun onStartListening() {
        super.onStartListening()
        refreshTile()
    }

    override fun onClick() {
        super.onClick()
        val now = System.currentTimeMillis()
        val nowAwake = !isAwake(applicationContext, now)
        record(applicationContext, now, nowAwake)
        refreshTile()
        val time = DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(now))
        val german = resources.configuration.locales[0].language == "de"
        val text = when {
            nowAwake && german -> "Wach seit $time"
            nowAwake -> "Awake since $time"
            german -> "Wieder eingeschlafen – gute Nacht"
            else -> "Back to sleep — good night"
        }
        Toast.makeText(applicationContext, text, Toast.LENGTH_SHORT).show()
    }

    private fun refreshTile() {
        val tile = qsTile ?: return
        val now = System.currentTimeMillis()
        val awake = isAwake(applicationContext, now)
        tile.state = if (awake) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val since = lastMark(applicationContext)
            tile.subtitle = if (awake && since != null) {
                DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(since.first))
            } else {
                null
            }
        }
        tile.updateTile()
    }

    companion object {
        private const val TAG = "NightWakeTile"
        private const val PREFS = "openstrap_bedtime"
        private const val KEY = "night_marks"
        private const val KEEP = 200
        private const val STALE_MS = 4L * 60 * 60 * 1000

        /** (epoch ms, awake?) oldest first. */
        fun marks(ctx: Context): List<Pair<Long, Boolean>> =
            ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .getString(KEY, "")
                .orEmpty()
                .split(',')
                .mapNotNull { e ->
                    val p = e.trim().split(':')
                    val ms = p.getOrNull(0)?.toLongOrNull() ?: return@mapNotNull null
                    when (p.getOrNull(1)) {
                        "w" -> ms to true
                        "s" -> ms to false
                        else -> null
                    }
                }
                .sortedBy { it.first }

        private fun lastMark(ctx: Context): Pair<Long, Boolean>? = marks(ctx).lastOrNull()

        fun isAwake(ctx: Context, now: Long): Boolean {
            val last = lastMark(ctx) ?: return false
            return last.second && now - last.first < STALE_MS
        }

        private fun write(ctx: Context, list: List<Pair<Long, Boolean>>) {
            ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit()
                .putString(
                    KEY,
                    list.sortedBy { it.first }.takeLast(KEEP)
                        .joinToString(",") { "${it.first}:${if (it.second) "w" else "s"}" },
                )
                .commit()
        }

        fun record(ctx: Context, atMs: Long, awake: Boolean) {
            write(ctx, marks(ctx) + (atMs to awake))
            val engine = FlutterEngineCache.getInstance().get(EdgeApplication.ENGINE_ID)
            if (engine != null) {
                try {
                    MethodChannel(engine.dartExecutor.binaryMessenger, BedtimeTileService.CHANNEL)
                        .invokeMethod("nightMarked", atMs)
                } catch (e: Exception) {
                    Log.w(TAG, "could not nudge Dart: $e")
                }
            }
        }

        fun remove(ctx: Context, atMs: Long) {
            write(ctx, marks(ctx).filter { it.first != atMs })
        }
    }
}
