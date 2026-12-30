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
            saveSize(context, id, manager.getAppWidgetOptions(id))
            render(context, manager, id)
        }
        armMidnight(context)
    }

    override fun onAppWidgetOptionsChanged(
        context: Context, manager: AppWidgetManager, id: Int, options: android.os.Bundle
    ) {
        saveSize(context, id, options)
        render(context, manager, id)
        // The app draws the picture, so ask it to draw again at the new size.
        HomeWidgetBackgroundIntent.getBroadcast(context, Uri.parse("verba://redraw")).send()
    }

    override fun onEnabled(context: Context) = armMidnight(context)

    override fun onDeleted(context: Context, ids: IntArray) {
        val p = prefs(context)
        val left = p.getString("widgetIds", "")!!.split(",").filter { it.isNotEmpty() && it.toInt() !in ids }
        val e = p.edit().putString("widgetIds", left.joinToString(","))
        for (id in ids) e.remove("size_$id").remove("letterImage_$id").remove("emptyImage_$id")
        e.apply()
    }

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

    /**
     * Every widget has its own size, so the app draws one picture per widget (see widget_sync.dart).
     * It reads the list of widgets and their sizes from here.
     */
    private fun saveSize(context: Context, id: Int, options: android.os.Bundle) {
        val land = context.resources.configuration.orientation ==
            android.content.res.Configuration.ORIENTATION_LANDSCAPE
        val w = options.getInt(
            if (land) AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH else AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 0
        )
        val h = options.getInt(
            if (land) AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT else AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 0
        )
        if (w <= 0 || h <= 0) return
        val p = prefs(context)
        val ids = p.getString("widgetIds", "")!!.split(",").filter { it.isNotEmpty() }.toMutableSet()
        ids.add(id.toString())
        p.edit().putString("size_$id", "$w,$h").putString("widgetIds", ids.joinToString(",")).apply()
    }

    private fun render(context: Context, manager: AppWidgetManager, id: Int) {
        val p = prefs(context)
        val now = System.currentTimeMillis()
        val today = Math.floorDiv(now + TimeZone.getDefault().getOffset(now), 86_400_000L)
        val showLetter = p.getInt("letterDay", -1).toLong() == today
        val kind = if (showLetter) "letterImage" else "emptyImage"
        val path = p.getString("${kind}_$id", null) ?: p.getString(kind, null)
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
