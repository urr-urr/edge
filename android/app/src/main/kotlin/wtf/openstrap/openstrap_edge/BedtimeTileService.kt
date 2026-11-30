package wtf.openstrap.openstrap_edge

import android.content.Context
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import android.util.Log
import android.widget.Toast
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel
import java.text.DateFormat
import java.util.Date

/**
 * Quick Settings tile: "I'm going to bed".
 *
 * One tap records an IN-BED mark one minute from now (the time it takes to put
 * the phone down and lie down), which Dart uses for two things:
 *
 *  - the night timeline on the Sleep screen opens with "In bed" at that time,
 *    instead of at the first still minute the band happened to see;
 *  - the optional night sync pause starts right away rather than at its
 *    configured clock time.
 *
 * The mark is written to its own SharedPreferences file with commit() before
 * anything else, so it survives even when the Flutter engine is not running;
 * Dart reads the file through [CHANNEL] on its next start. When the engine is
 * alive it is nudged immediately.
 */
class BedtimeTileService : TileService() {

    override fun onStartListening() {
        super.onStartListening()
        refreshTile()
    }

    override fun onClick() {
        super.onClick()
        val at = System.currentTimeMillis() + IN_BED_DELAY_MS
        record(applicationContext, at)
        refreshTile()
        val time = DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(at))
        val german = resources.configuration.locales[0].language == "de"
        val text = if (german) "Gute Nacht – im Bett ab $time" else "Good night — in bed from $time"
        Toast.makeText(applicationContext, text, Toast.LENGTH_SHORT).show()
    }

    private fun refreshTile() {
        val tile = qsTile ?: return
        val last = lastMark(applicationContext)
        // ACTIVE for the night the mark belongs to, so the tile reads as "done"
        // until the morning; tapping again simply records a newer mark.
        val recent = last != null &&
            System.currentTimeMillis() - last < ACTIVE_FOR_MS
        tile.state = if (recent) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            tile.subtitle = if (recent) {
                DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(last!!))
            } else {
                null
            }
        }
        tile.updateTile()
    }

    companion object {
        private const val TAG = "BedtimeTile"
        const val CHANNEL = "openstrap/bedtime"
        private const val PREFS = "openstrap_bedtime"
        private const val KEY_MARKS = "marks"
        private const val IN_BED_DELAY_MS = 60_000L
        private const val ACTIVE_FOR_MS = 12L * 60 * 60 * 1000
        private const val KEEP = 60

        private fun marks(ctx: Context): List<Long> =
            ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .getString(KEY_MARKS, "")
                .orEmpty()
                .split(',')
                .mapNotNull { it.trim().toLongOrNull() }

        private fun lastMark(ctx: Context): Long? = marks(ctx).maxOrNull()

        fun record(ctx: Context, atMs: Long) {
            val next = (marks(ctx) + atMs).sorted().takeLast(KEEP)
            ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit()
                .putString(KEY_MARKS, next.joinToString(","))
                .commit()
            val engine = FlutterEngineCache.getInstance().get(EdgeApplication.ENGINE_ID)
            if (engine != null) {
                try {
                    MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
                        .invokeMethod("marked", atMs)
                } catch (e: Exception) {
                    Log.w(TAG, "could not nudge Dart: $e")
                }
            }
        }

        private fun remove(ctx: Context, atMs: Long) {
            val next = marks(ctx).filter { it != atMs }
            ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit()
                .putString(KEY_MARKS, next.joinToString(","))
                .commit()
        }

        /** Dart side: lib/sync/bedtime_marks.dart. */
        fun register(engine: FlutterEngine, context: Context) {
            val app = context.applicationContext
            MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
                .setMethodCallHandler { call, result ->
                    when (call.method) {
                        "marks" -> result.success(marks(app))
                        "add" -> {
                            val at = call.argument<Number>("atMs")?.toLong()
                            if (at == null) {
                                result.success(false)
                            } else {
                                record(app, at)
                                result.success(true)
                            }
                        }
                        // The "Awake in the night" tile's marks, as
                        // [epochMs, 1 = awake / 0 = asleep again] pairs.
                        "nightMarks" -> result.success(
                            NightWakeTileService.marks(app).flatMap {
                                listOf(it.first, if (it.second) 1L else 0L)
                            },
                        )
                        "removeNightMark" -> {
                            val at = call.argument<Number>("atMs")?.toLong()
                            if (at != null) NightWakeTileService.remove(app, at)
                            result.success(at != null)
                        }
                        "remove" -> {
                            val at = call.argument<Number>("atMs")?.toLong()
                            if (at != null) remove(app, at)
                            result.success(at != null)
                        }
                        else -> result.notImplemented()
                    }
                }
        }
    }
}
