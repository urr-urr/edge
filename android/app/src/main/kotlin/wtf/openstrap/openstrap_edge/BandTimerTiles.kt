package wtf.openstrap.openstrap_edge

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import android.widget.Toast

/**
 * Quick Settings tiles for band routines (Edge+): three fixed slots, because
 * Android only knows the tiles declared in the manifest. Each slot carries the
 * routine the user put on it in the app (see [BandTimers.assignTile]); the
 * tile shows that routine's name, tap starts it, tap again stops it. An empty
 * slot opens the app.
 */
abstract class BandTimerTileBase(private val slot: Int) : TileService() {

    override fun onStartListening() {
        super.onStartListening()
        refreshTile()
    }

    override fun onClick() {
        super.onClick()
        val ctx = applicationContext
        val r = BandTimers.tileRoutine(ctx, slot)
        if (r == null) {
            openApp()
            return
        }
        val text = BandTimers.toggleRoutine(ctx, r.id)
        refreshTile()
        Toast.makeText(ctx, text, Toast.LENGTH_LONG).show()
    }

    private fun openApp() {
        val intent = Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startActivityAndCollapse(
                PendingIntent.getActivity(this, 0, intent, PendingIntent.FLAG_IMMUTABLE),
            )
        } else {
            @Suppress("DEPRECATION")
            startActivityAndCollapse(intent)
        }
    }

    private fun refreshTile() {
        val tile = qsTile ?: return
        val ctx = applicationContext
        val german = BandTimers.isGerman(ctx)
        val r = BandTimers.tileRoutine(ctx, slot)
        val run = r?.let { BandTimers.runOf(ctx, it.id) }
        tile.label = r?.name?.ifBlank { null }
            ?: if (german) "Band-Timer $slot" else "Band timer $slot"
        tile.state = if (run != null) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            tile.subtitle = when {
                r == null -> if (german) "In der App belegen" else "Set up in the app"
                run != null -> {
                    val next = run.at.first()
                    val left = run.at.size
                    if (german) "nächste ${BandTimers.clock(next)} · noch $left"
                    else "next ${BandTimers.clock(next)} · $left left"
                }
                else -> stepsLabel(r.steps)
            }
        }
        tile.updateTile()
    }

    companion object {
        /** "5 · 11 min", "0:30 · 2 min". */
        fun stepsLabel(steps: List<Int>): String {
            val parts = steps.map { s ->
                if (s % 60 == 0) "${s / 60}" else "${s / 60}:${(s % 60).toString().padStart(2, '0')}"
            }
            return parts.joinToString(" · ") + " min"
        }
    }
}

class BandTimerTile1Service : BandTimerTileBase(1)
class BandTimerTile2Service : BandTimerTileBase(2)
class BandTimerTile3Service : BandTimerTileBase(3)

/** The exact alarm, plus re-arming after a reboot or an app update. */
class BandTimerReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            BandTimers.ACTION_FIRE -> BandTimers.onAlarm(context)
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            "android.intent.action.QUICKBOOT_POWERON",
            "android.app.action.SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED",
            -> BandTimers.restore(context)
        }
    }
}

/**
 * Target of the home-screen and long-press shortcuts: start or stop the
 * routine, say so in a toast, and close again without showing anything.
 */
class BandTimerShortcutActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val id = intent?.getStringExtra(BandTimers.EXTRA_ROUTINE)
        if (intent?.action == BandTimers.ACTION_TOGGLE && !id.isNullOrEmpty()) {
            val text = BandTimers.toggleRoutine(applicationContext, id)
            Toast.makeText(applicationContext, text, Toast.LENGTH_LONG).show()
        }
        finish()
    }
}
