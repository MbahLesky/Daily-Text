package com.lespadev.jwdailytextwidget

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetPlugin
import org.json.JSONException
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

/**
 * Renders today's text onto the home screen widget.
 *
 * The app stores several days at once (see HomeWidgetService.encodeDays), and
 * the day is chosen here on every redraw, so the widget changes over at
 * midnight without the app running or a network connection.
 */
class DailyTextWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        val today = findToday(context)
        val jwpubUri = today?.optString("jwpubUri")
        val webUri = today?.optString("webUri")

        // With no text for today this opens the app, which downloads it.
        val pendingIntent = WidgetTapHandler.buildPendingIntent(context, jwpubUri, webUri)
        val footerText = when {
            today == null -> "Tap to open the app"
            WidgetTapHandler.isJwLibraryInstalled(context) -> "Tap to open in JW Library"
            else -> "Tap to read on WOL"
        }

        for (widgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.daily_text_widget)
            views.setTextViewText(
                R.id.widget_scripture,
                today?.optString("scripture") ?: "Today's text isn't downloaded yet",
            )
            views.setTextViewText(
                R.id.widget_comment,
                today?.optString("comment") ?: "Connect to the internet and open the app.",
            )
            views.setTextViewText(R.id.widget_date, today?.optString("dateTitle") ?: "")
            views.setTextViewText(R.id.widget_footer, footerText)

            if (pendingIntent != null) {
                views.setOnClickPendingIntent(R.id.widget_root, pendingIntent)
            }
            appWidgetManager.updateAppWidget(widgetId, views)
        }

        scheduleMidnightUpdate(context)
    }

    override fun onDisabled(context: Context) {
        val alarms = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        alarms.cancel(midnightIntent(context, IntArray(0)))
    }

    private fun findToday(context: Context): JSONObject? {
        val days = HomeWidgetPlugin.getData(context).getString("days", null) ?: return null
        // Locale.US keeps the digits and calendar the same as the Dart side's keys.
        val todayKey = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date())
        return try {
            JSONObject(days).optJSONObject(todayKey)
        } catch (e: JSONException) {
            null
        }
    }

    /**
     * Redraws just after midnight. The alarm is inexact, so it needs no
     * permission; updatePeriodMillis is the backstop if the phone delays it.
     */
    private fun scheduleMidnightUpdate(context: Context) {
        val widgetIds = AppWidgetManager.getInstance(context)
            .getAppWidgetIds(ComponentName(context, DailyTextWidgetProvider::class.java))
        if (widgetIds.isEmpty()) return

        val nextMidnight = Calendar.getInstance().apply {
            add(Calendar.DAY_OF_YEAR, 1)
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 5)
            set(Calendar.MILLISECOND, 0)
        }
        val alarms = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        alarms.setAndAllowWhileIdle(
            AlarmManager.RTC_WAKEUP,
            nextMidnight.timeInMillis,
            midnightIntent(context, widgetIds),
        )
    }

    private fun midnightIntent(context: Context, widgetIds: IntArray): PendingIntent {
        val intent = Intent(context, DailyTextWidgetProvider::class.java)
            .setAction(AppWidgetManager.ACTION_APPWIDGET_UPDATE)
            .putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, widgetIds)
        return PendingIntent.getBroadcast(
            context,
            0,
            intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
    }
}
