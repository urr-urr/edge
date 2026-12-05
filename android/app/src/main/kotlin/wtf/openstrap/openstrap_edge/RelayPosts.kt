package wtf.openstrap.openstrap_edge

import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.Parcelable
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import notification.listener.service.NotificationListener
import java.util.concurrent.Executors

/**
 * What the band-notification relay needs to know about a post beyond "this app
 * posted something", which is all the listener plugin forwards (fork addition).
 *
 * The plugin hands over every post, including silent ones, the ones Do Not
 * Disturb holds back and the ones that are not news: an app re-posting what it already showed, as
 * WhatsApp does for every other unread chat when one is opened. Both answers
 * are in what the system gives the listener, so this reads them off the live
 * service: the ranking (may it interrupt, does it make a sound) and the times
 * (when the newest message in it arrived). No title, text or sender name is
 * read, only whether a message has a sender, so one's own reply is not news.
 *
 * Dart side: lib/notify/relay_posts.dart.
 */
object RelayPosts {
    private const val TAG = "RelayPosts"
    const val CHANNEL = "openstrap/relay_posts"

    // getActiveNotifications is a binder call carrying every icon and picture
    // on the shade: never on the main thread.
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    fun register(engine: FlutterEngine, context: Context) {
        val app = context.applicationContext
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "dnd") {
                    // Here, not on the worker: it has to answer even while a
                    // snapshot is stuck there.
                    result.success(dndOn(app))
                    return@setMethodCallHandler
                }
                if (call.method != "snapshot") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val pkg = call.argument<String>("package")
                if (pkg.isNullOrEmpty()) {
                    result.error("bad_args", "expected package", null)
                    return@setMethodCallHandler
                }
                worker.execute {
                    val out = try {
                        snapshot(app, pkg)
                    } catch (e: Exception) {
                        Log.w(TAG, "snapshot failed: $e")
                        null
                    }
                    main.post { result.success(out) }
                }
            }
    }

    /**
     * `dnd`: whether the phone is in any Do Not Disturb mode right now.
     * `posts`: the package's notifications currently showing, or null when the
     * listener is not connected and nothing can be said about them.
     */
    private fun snapshot(ctx: Context, pkg: String): Map<String, Any?> {
        val dnd = dndOn(ctx)
        val service = NotificationListener.getInstance()
        if (service == null || !NotificationListener.isConnected) {
            return mapOf("dnd" to dnd, "posts" to null)
        }
        val active: Array<StatusBarNotification>
        val ranking: NotificationListenerService.RankingMap?
        try {
            active = service.activeNotifications
                ?: return mapOf("dnd" to dnd, "posts" to null)
            ranking = service.currentRanking
        } catch (e: Exception) {
            // Unbound between the check above and here: the Do Not Disturb
            // state still stands.
            Log.w(TAG, "listener not answering: $e")
            return mapOf("dnd" to dnd, "posts" to null)
        }
        val posts = active.filter { it.packageName == pkg }.map { sbn ->
            val n = sbn.notification
            mapOf(
                "key" to sbn.key,
                "group" to sbn.groupKey,
                "summary" to ((n.flags and Notification.FLAG_GROUP_SUMMARY) != 0),
                "ongoing" to ((n.flags and
                    (Notification.FLAG_ONGOING_EVENT or
                        Notification.FLAG_FOREGROUND_SERVICE)) != 0),
                "alertOnce" to ((n.flags and Notification.FLAG_ONLY_ALERT_ONCE) != 0),
                "postMs" to sbn.postTime,
                "whenMs" to n.`when`,
                "messageMs" to newestIncomingMessageMs(n),
                "blocked" to blocked(ranking, sbn.key, dnd),
                "silent" to silent(ranking, sbn),
                "viaHeader" to (n.group != null &&
                    (n.flags and Notification.FLAG_GROUP_SUMMARY) == 0 &&
                    n.groupAlertBehavior == Notification.GROUP_ALERT_SUMMARY),
            )
        }
        return mapOf("dnd" to dnd, "posts" to posts)
    }

    /**
     * Whether any Do Not Disturb mode is on: "Do Not Disturb" itself, bedtime,
     * a schedule, whatever it lets through. Asked three ways, and one yes is
     * enough: a buzz too few, not one too many.
     */
    private fun dndOn(ctx: Context): Boolean {
        fun quiet(filter: Int) =
            filter == NotificationManager.INTERRUPTION_FILTER_PRIORITY ||
                filter == NotificationManager.INTERRUPTION_FILTER_NONE ||
                filter == NotificationManager.INTERRUPTION_FILTER_ALARMS
        try {
            val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (quiet(nm.currentInterruptionFilter)) return true
        } catch (e: Exception) {
            Log.w(TAG, "filter: $e")
        }
        try {
            val service = NotificationListener.getInstance()
            if (service != null && NotificationListener.isConnected &&
                quiet(service.currentInterruptionFilter)
            ) {
                return true
            }
        } catch (e: Exception) {
            Log.w(TAG, "listener filter: $e")
        }
        return try {
            Settings.Global.getInt(ctx.contentResolver, "zen_mode", 0) != 0
        } catch (e: Exception) {
            Log.w(TAG, "zen_mode: $e")
            false
        }
    }

    /**
     * Whether the system keeps this notification from interrupting: it does not
     * pass Do Not Disturb, or its app is paused. With no ranking for it, an
     * active Do Not Disturb counts as blocking: a buzz too few, not one at night.
     */
    private fun blocked(
        map: NotificationListenerService.RankingMap?,
        key: String,
        dnd: Boolean,
    ): Boolean {
        val r = NotificationListenerService.Ranking()
        if (map == null || !map.getRanking(key, r)) return dnd
        if (!r.matchesInterruptionFilter()) return true
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && r.isSuspended
    }

    /**
     * Whether the phone shows this without a sound or vibration of its own: the
     * user (or the app) put its channel or conversation on "Silent", or it is a
     * bundle header that leaves the alerting to its members. The phone's ringer
     * being off is a different thing and does not make a notification silent.
     */
    private fun silent(
        map: NotificationListenerService.RankingMap?,
        sbn: StatusBarNotification,
    ): Boolean {
        val n = sbn.notification
        if ((n.flags and Notification.FLAG_GROUP_SUMMARY) != 0 &&
            n.groupAlertBehavior == Notification.GROUP_ALERT_CHILDREN
        ) {
            return true
        }
        val r = NotificationListenerService.Ranking()
        if (map == null || !map.getRanking(sbn.key, r)) return false
        // IMPORTANCE_UNSPECIFIED is negative and says nothing.
        return r.importance in
            NotificationManager.IMPORTANCE_NONE..NotificationManager.IMPORTANCE_LOW
    }

    /**
     * When the newest message from someone else arrived, for a notification in
     * the messaging style; 0 for any other. A message with no sender is the
     * user's own (a quick reply shown back).
     */
    private fun newestIncomingMessageMs(n: Notification): Long {
        val extras: Bundle = n.extras ?: return 0L
        @Suppress("DEPRECATION")
        val raw: Array<Parcelable>? = extras.getParcelableArray(Notification.EXTRA_MESSAGES)
        if (raw.isNullOrEmpty()) return 0L
        var newest = 0L
        for (p in raw) {
            val b = p as? Bundle ?: continue
            if (!b.containsKey("sender") && !b.containsKey("sender_person")) continue
            val t = b.getLong("time", 0L)
            if (t > newest) newest = t
        }
        return newest
    }
}
