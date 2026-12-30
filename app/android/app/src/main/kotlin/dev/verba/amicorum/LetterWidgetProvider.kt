package dev.verba.amicorum

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.Typeface
import android.text.StaticLayout
import android.text.TextPaint
import android.text.TextUtils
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
        for (id in ids) e.remove("size_$id").remove("paper_$id")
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

    /** The app may store a whole number as Int or Long (a colour does not fit an Int). */
    private fun num(p: android.content.SharedPreferences, key: String, fallback: Long): Long =
        (p.all[key] as? Number)?.toLong() ?: fallback

    private fun render(context: Context, manager: AppWidgetManager, id: Int) {
        val p = prefs(context)
        val now = System.currentTimeMillis()
        val today = Math.floorDiv(now + TimeZone.getDefault().getOffset(now), 86_400_000L)
        val showLetter = num(p, "letterDay", -1) == today &&
            !p.getString("message", "").isNullOrEmpty()

        val views = RemoteViews(context.packageName, R.layout.widget_letter)
        val dm = context.resources.displayMetrics
        val size = p.getString("size_$id", null)?.split(",")?.mapNotNull { it.toIntOrNull() }
        if (size != null && size.size == 2) {
            // Drawn here, at the widget's own size, so the text is never stretched or squashed.
            var density = dm.density
            val wDp = size[0].toFloat()
            val hDp = size[1].toFloat()
            while (wDp * density * hDp * density > 1_000_000f && density > 1f) density -= 0.2f
            val bitmap = drawWidget(context, p, id, wDp, hDp, density, showLetter)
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

    private fun drawWidget(
        context: Context, p: android.content.SharedPreferences, id: Int,
        wDp: Float, hDp: Float, density: Float, showLetter: Boolean
    ): Bitmap {
        val w = (wDp * density).toInt().coerceAtLeast(1)
        val h = (hDp * density).toInt().coerceAtLeast(1)
        val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)

        // The paper, drawn by the app (backgrounds, rounded corners).
        val paperPath = p.getString("paper_$id", null) ?: p.getString("paper", null)
        val paper = paperPath?.let { BitmapFactory.decodeFile(it) }
        if (paper != null) {
            canvas.drawBitmap(paper, null, Rect(0, 0, w, h), Paint(Paint.FILTER_BITMAP_FLAG))
            paper.recycle()
        }

        val ink = num(p, "ink", Color.BLACK.toLong()).toInt()
        val soft = num(p, "softInk", ink.toLong()).toInt()
        val scale = p.getString("textScale", "1")?.toFloatOrNull() ?: 1f
        val showName = p.getBoolean("showName", true)
        val typeface = try {
            Typeface.createFromAsset(context.assets, p.getString("fontFile", "")!!)
        } catch (e: Exception) {
            Typeface.SERIF
        }

        val pad = minOf(16f * density, h * 0.12f)
        val innerW = (w - 2 * pad).toInt().coerceAtLeast(1)
        val innerH = h - 2 * pad

        fun layout(text: String, spDp: Float, color: Int, maxLines: Int = Int.MAX_VALUE): StaticLayout {
            val tp = TextPaint(Paint.ANTI_ALIAS_FLAG)
            tp.typeface = typeface
            tp.color = color
            tp.textSize = spDp * density
            return StaticLayout.Builder.obtain(text, 0, text.length, tp, innerW)
                .setLineSpacing(0f, 1.08f)
                .setMaxLines(maxLines)
                .setEllipsize(TextUtils.TruncateAt.END)
                .build()
        }

        if (!showLetter) {
            val sp = minOf(20f * scale, innerH / density / 1.4f)
            val l = layout("No letter yet", sp, soft, 1)
            canvas.save()
            canvas.translate(pad + (innerW - l.getLineWidth(0)) / 2f, (h - l.height) / 2f)
            l.draw(canvas)
            canvas.restore()
            return bitmap
        }

        val message = p.getString("message", "")!!
        val name = p.getString("author", "")!!
        val gap = 6f * density
        var body: StaticLayout? = null
        var label: StaticLayout? = null
        for (withLabel in if (showName) listOf(true, false) else listOf(false)) {
            val minSp = if (withLabel) 10f else 7f
            var sp = 28f * scale
            while (true) {
                val b = layout(message, sp, ink)
                val l = if (withLabel) layout("from $name", minOf(15f * scale, sp * 0.62f), soft, 1) else null
                body = b; label = l
                val used = b.height + (if (l == null) 0f else l.height + gap)
                if (used <= innerH || sp <= minSp) break
                sp -= 1f
            }
            val used = body!!.height + (if (label == null) 0f else label.height + gap)
            if (used <= innerH) break
        }
        // Still too long at the smallest size: cut the end with "…" rather than shrink further.
        if (body!!.height + (if (label == null) 0f else label.height + gap) > innerH) {
            val lineH = body.height / body.lineCount.toFloat()
            val room = innerH - (if (label == null) 0f else label.height + gap)
            val lines = maxOf(1, (room / lineH).toInt())
            val tp = body.paint
            body = StaticLayout.Builder.obtain(message, 0, message.length, tp, innerW)
                .setLineSpacing(0f, 1.08f).setMaxLines(lines).setEllipsize(TextUtils.TruncateAt.END).build()
        }
        val used = body!!.height + (if (label == null) 0f else label.height + gap)
        val top = pad + maxOf(0f, (innerH - used) / 2f)
        canvas.save(); canvas.translate(pad, top); body.draw(canvas); canvas.restore()
        if (label != null) {
            canvas.save(); canvas.translate(pad, top + body.height + gap); label.draw(canvas); canvas.restore()
        }
        return bitmap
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
