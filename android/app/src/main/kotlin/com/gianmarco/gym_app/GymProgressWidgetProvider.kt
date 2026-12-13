package com.gianmarco.gym_app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Shader
import android.widget.RemoteViews
import org.json.JSONArray

/** Widget Progressi: percentuale e curva dei microcicli, gli stessi dati della card Progressi in Home (li scrive _updateWidgetData). */
class GymProgressWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray) {
        for (id in appWidgetIds) update(context, appWidgetManager, id)
    }

    companion object {

        /** Curva come _SparkPainter della Home: linea nel colore accento con riempimento sfumato. */
        private fun chart(points: List<Double>, accent: Int, w: Int = 480, h: Int = 220): Bitmap {
            val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
            if (points.size < 2) return bmp
            val lo = points.minOrNull() ?: 0.0
            val span = ((points.maxOrNull() ?: 0.0) - lo).takeIf { it > 0 } ?: 1.0
            val stroke = 7f
            fun x(i: Int) = stroke + i * (w - 2 * stroke) / (points.size - 1)
            fun y(v: Double) = (stroke + (1 - (v - lo) / span) * (h - 2 * stroke)).toFloat()
            val line = Path().apply {
                moveTo(x(0), y(points[0]))
                for (i in 1 until points.size) lineTo(x(i), y(points[i]))
            }
            val fill = Path(line).apply { lineTo(x(points.size - 1), h.toFloat()); lineTo(x(0), h.toFloat()); close() }
            val c = Canvas(bmp)
            c.drawPath(fill, Paint(Paint.ANTI_ALIAS_FLAG).apply {
                shader = LinearGradient(0f, 0f, 0f, h.toFloat(), (accent and 0x00FFFFFF) or 0x66000000, accent and 0x00FFFFFF, Shader.TileMode.CLAMP)
            })
            c.drawPath(line, Paint(Paint.ANTI_ALIAS_FLAG).apply {
                style = Paint.Style.STROKE; strokeWidth = stroke; color = accent
                strokeJoin = Paint.Join.ROUND; strokeCap = Paint.Cap.ROUND
            })
            return bmp
        }

        fun update(context: Context, appWidgetManager: AppWidgetManager, widgetId: Int) {
            val views = RemoteViews(context.packageName, R.layout.gym_progress_widget)
            try {
                val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                val accent = try { prefs.getLong("flutter.accent_color", 0xFF00F2FFL).toInt() } catch (_: ClassCastException) { prefs.getInt("flutter.accent_color", 0xFF00F2FF.toInt()) }
                val a = JSONArray(prefs.getString("flutter.widget_progress", "[]") ?: "[]")
                val points = List(a.length()) { a.getDouble(it) }
                prefs.getString("flutter.widget_progress_title", null)?.let { views.setTextViewText(R.id.progress_title, it) }
                views.setTextViewText(R.id.progress_gain, prefs.getString("flutter.widget_progress_gain", "—") ?: "—")
                views.setTextColor(R.id.progress_gain, accent)
                views.setTextViewText(R.id.progress_sub, prefs.getString("flutter.widget_progress_sub", "") ?: "")
                views.setImageViewBitmap(R.id.progress_chart, chart(points, accent))
            } catch (_: Exception) {
                views.setTextViewText(R.id.progress_gain, "GymApp")
            }
            val open = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            views.setOnClickPendingIntent(R.id.progress_root,
                PendingIntent.getActivity(context, 3, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }
}
