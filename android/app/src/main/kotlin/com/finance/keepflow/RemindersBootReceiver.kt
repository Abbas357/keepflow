package com.finance.keepflow

import android.content.Context
import android.content.Intent
import com.dexterous.flutterlocalnotifications.ScheduledNotificationBootReceiver
import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant

/**
 * Sets the reminders again after a restart. The plugin would ring each time missed while the phone was off, all at
 * once: here a reminder keeps only its last one.
 */
class RemindersBootReceiver : ScheduledNotificationBootReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        try {
            keepLastMissed(context)
        } catch (_: Exception) {
            // Better every one than none.
        }
        super.onReceive(context, intent)
    }

    private fun keepLastMissed(context: Context) {
        val prefs = context.getSharedPreferences(STORE, Context.MODE_PRIVATE)
        val kept = lastMissed(prefs.getString(STORE, null) ?: return, System.currentTimeMillis())
        prefs.edit().putString(STORE, kept).commit()
    }

    companion object {
        /** Where the plugin keeps what it has to show. */
        private const val STORE = "scheduled_notifications"

        /** [json] without the times before [now] of a reminder that also has a later one before [now]. */
        fun lastMissed(json: String, now: Long): String {
            val all = JSONArray(json)
            val last = HashMap<String, Long>()
            val times = List(all.length()) { i ->
                val ring = try {
                    JSONObject(all.getJSONObject(i).getString("payload"))
                } catch (_: Exception) {
                    return@List null
                }
                val id = ring.optString("r")
                val at = try {
                    Instant.parse(ring.optString("at")).toEpochMilli()
                } catch (_: Exception) {
                    return@List null
                }
                if (at <= now) last[id] = maxOf(at, last[id] ?: 0)
                id to at
            }
            val kept = JSONArray()
            for (i in 0 until all.length()) {
                val (id, at) = times[i] ?: ("" to Long.MAX_VALUE)
                if (at > now || at == last[id]) kept.put(all.getJSONObject(i))
            }
            return kept.toString()
        }
    }
}
