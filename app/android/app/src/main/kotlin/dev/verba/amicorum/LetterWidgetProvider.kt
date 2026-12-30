package dev.verba.amicorum

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.net.Uri
import es.antonborri.home_widget.HomeWidgetBackgroundIntent
import android.view.View
import android.widget.RemoteViews
import java.util.Calendar
import java.util.TimeZone

/**
 * Shows today's letter as a picture the app has drawn (see widget_sync.dart). This side only picks
 * the picture: at midnight it swaps to "No letter yet" until the app's background job has run.
 */
class LetterWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        for (id in ids) {
            saveSize(context, manager.getAppWidgetOptions(id))
            render(context, manager, id)
        }
        armMidnight(context)
    }

    override fun onAppWidgetOptionsChanged(
        context: Context, manager: AppWidgetManager, id: Int, options: android.os.Bundle
    ) {
        saveSize(context, options)
        render(context, manager, id)
        // The app draws the picture, so ask it to draw again at the new size.
        HomeWidgetBackgroundIntent.getBroadcast(context, Uri.parse("verba://redraw")).send()
    }

    override fun onEnabled(context: Context) = armMidnight(context)

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == ACTION_NEW_DAY) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, LetterWidgetProvider::class.java))
            onUpdate(context, manager, ids)
        }
    }

    private fun prefs(context: Context) =
        context.getSharedPreferences("HomeWidgetPreferences", Context.MODE_PRIVATE)

    /** The app reads these to draw the picture at the right size. */
    private fun saveSize(context: Context, options: android.os.Bundle) {
        val w = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 0)
        val h = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 0)
        if (w > 0 && h > 0) prefs(context).edit().putInt("widgetW", w).putInt("widgetH", h).apply()
    }

    private fun render(context: Context, manager: AppWidgetManager, id: Int) {
        val p = prefs(context)
        val now = System.currentTimeMillis()
        val today = Math.floorDiv(now + TimeZone.getDefault().getOffset(now), 86_400_000L)
        val showLetter = p.getInt("letterDay", -1).toLong() == today
        val path = if (showLetter) p.getString("letterImage", null) else p.getString("emptyImage", null)
        val bitmap = path?.let { BitmapFactory.decodeFile(it) }

        val views = RemoteViews(context.packageName, R.layout.widget_letter)
        if (bitmap != null) {
            views.setImageViewBitmap(R.id.widget_image, bitmap)
            views.setViewVisibility(R.id.widget_hint, View.GONE)
        } else {
            views.setViewVisibility(R.id.widget_hint, View.VISIBLE)
        }
        val open = context.packageManager.getLaunchIntentForPackage(context.packageName)
        if (open != null) {
            views.setOnClickPendingIntent(
                R.id.widget_root,
                PendingIntent.getActivity(context, 0, open, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            )
        }
        manager.updateAppWidget(id, views)
    }

    private fun armMidnight(context: Context) {
        val next = Calendar.getInstance().apply {
            add(Calendar.DAY_OF_YEAR, 1)
            set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 1); set(Calendar.MILLISECOND, 0)
        }
        val intent = Intent(context, LetterWidgetProvider::class.java).setAction(ACTION_NEW_DAY)
        val pending = PendingIntent.getBroadcast(
            context, 1, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        val alarms = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        alarms.setAndAllowWhileIdle(AlarmManager.RTC, next.timeInMillis, pending)
    }

    companion object {
        const val ACTION_NEW_DAY = "dev.verba.amicorum.NEW_DAY"
    }
}
