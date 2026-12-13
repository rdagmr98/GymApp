package com.gianmarco.gym_app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.os.Bundle
import android.view.View
import android.widget.RemoteViews
import org.json.JSONArray

class GymWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray) {
        for (widgetId in appWidgetIds) updateWidget(context, appWidgetManager, widgetId)
    }

    override fun onAppWidgetOptionsChanged(context: Context, appWidgetManager: AppWidgetManager, appWidgetId: Int, newOptions: Bundle) {
        super.onAppWidgetOptionsChanged(context, appWidgetManager, appWidgetId, newOptions)
        updateWidget(context, appWidgetManager, appWidgetId)
    }

    companion object {

        private fun jsonList(prefs: SharedPreferences, key: String): List<String> = try {
            val a = JSONArray(prefs.getString(key, "[]") ?: "[]")
            List(a.length()) { a.getString(it) }
        } catch (_: Exception) { emptyList() }

        // Flutter salva gli int come Long, i vecchi valori possono essere Int.
        private fun prefLong(prefs: SharedPreferences, key: String, def: Long): Long = try {
            prefs.getLong(key, def)
        } catch (_: ClassCastException) { prefs.getInt(key, def.toInt()).toLong() }

        private fun muscleDrawable(name: String): Int = when (name) {
            "petto" -> R.drawable.wm_petto
            "dorso" -> R.drawable.wm_dorso
            "spalle" -> R.drawable.wm_spalle
            "braccia" -> R.drawable.wm_braccia
            "bicipiti" -> R.drawable.wm_bicipiti
            "tricipiti" -> R.drawable.wm_tricipiti
            "gambe" -> R.drawable.wm_gambe
            "quadricipiti" -> R.drawable.wm_quadricipiti
            "femorali" -> R.drawable.wm_femorali
            "glutei" -> R.drawable.wm_glutei
            "pull" -> R.drawable.wm_pull
            "push" -> R.drawable.wm_push
            else -> R.drawable.wm_badge_icon
        }

        private val badgeIds = intArrayOf(
            R.id.widget_badge_1, R.id.widget_badge_2, R.id.widget_badge_3,
            R.id.widget_badge_4, R.id.widget_badge_5, R.id.widget_badge_6,
            R.id.widget_badge_7
        )

        private val thumbIds = intArrayOf(
            R.id.widget_thumb_1, R.id.widget_thumb_2, R.id.widget_thumb_3,
            R.id.widget_thumb_4, R.id.widget_thumb_5
        )

        /** Primo fotogramma della GIF (asset Flutter) su riquadro bianco arrotondato, come le miniature della Home. */
        private fun thumb(context: Context, path: String, px: Int = 168): Bitmap? = try {
            val src = context.assets.open("flutter_assets/$path").use { BitmapFactory.decodeStream(it) }
            src?.let {
                val out = Bitmap.createBitmap(px, px, Bitmap.Config.ARGB_8888)
                val c = Canvas(out)
                val p = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG).apply { color = Color.WHITE }
                c.drawRoundRect(RectF(0f, 0f, px.toFloat(), px.toFloat()), px * 0.14f, px * 0.14f, p)
                val s = px * 0.9f / maxOf(it.width, it.height)
                val w = it.width * s
                val h = it.height * s
                c.drawBitmap(it, null, RectF((px - w) / 2, (px - h) / 2, (px + w) / 2, (px + h) / 2), p)
                out
            }
        } catch (_: Exception) { null }

        /** «Oggi / Ieri / N giorni fa / Mai fatto» come _lastTrainedLabel della Home: [ms] = ultimo allenamento, testi nella lingua dell'app. */
        private fun lastLabel(ms: Long?, labels: List<String>): String {
            fun l(i: Int, def: String) = labels.getOrNull(i) ?: def
            if (ms == null) return l(4, "")
            return when (val d = (System.currentTimeMillis() - ms) / 86_400_000L) {
                0L -> l(1, "Oggi")
                1L -> l(2, "Ieri")
                else -> "$d ${l(3, "giorni fa")}"
            }
        }

        fun updateWidget(context: Context, appWidgetManager: AppWidgetManager, widgetId: Int) {
            // Dimensioni sempre dalle opzioni del widget: chi aggiorna dall'app non le conosce.
            val height = appWidgetManager.getAppWidgetOptions(widgetId).getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 130)
            // Grande solo se c'è altezza per la riga di miniature, altrimenti resterebbe schiacciata.
            val large = height >= 220
            val views = RemoteViews(context.packageName, if (large) R.layout.gym_widget_large else R.layout.gym_widget)
            try {
                val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                val accent = prefLong(prefs, "flutter.accent_color", 0xFF00F2FFL).toInt()
                val labels = jsonList(prefs, "flutter.widget_labels")
                val names = jsonList(prefs, "flutter.widget_session_names")
                val done = jsonList(prefs, "flutter.widget_done").toSet()

                views.setTextViewText(R.id.widget_streak, "🔥 ${prefLong(prefs, "flutter.widget_streak", 0L)}")
                labels.getOrNull(0)?.let { views.setTextViewText(R.id.widget_title, it) }
                views.setTextViewText(R.id.widget_workout, prefs.getString("flutter.widget_next_workout", "—") ?: "—")
                views.setTextColor(R.id.widget_workout, accent)
                views.setTextViewText(R.id.widget_last, lastLabel(prefs.getString("flutter.widget_next_last", "")?.toLongOrNull(), labels))
                views.setImageViewResource(R.id.widget_muscle, muscleDrawable(prefs.getString("flutter.widget_next_muscle", "") ?: ""))
                views.setInt(R.id.widget_play_bg, "setColorFilter", accent)

                // Badge come nella Home: fatti = cornice arancio, da fare = grigio spento.
                for (i in badgeIds.indices) {
                    val id = badgeIds[i]
                    val name = names.getOrNull(i)
                    if (name == null) { views.setViewVisibility(id, View.GONE); continue }
                    val isDone = name in done
                    views.setViewVisibility(id, View.VISIBLE)
                    views.setInt(id, "setBackgroundResource", if (isDone) R.drawable.widget_badge_done else R.drawable.widget_badge_pending)
                    views.setInt(id, "setImageAlpha", if (isDone) 255 else 60)
                }
                if (large) {
                    val gifs = jsonList(prefs, "flutter.widget_next_gifs")
                    for (i in thumbIds.indices) {
                        val bmp = gifs.getOrNull(i)?.let { thumb(context, it) }
                        if (bmp == null) views.setViewVisibility(thumbIds[i], View.GONE)
                        else views.setImageViewBitmap(thumbIds[i], bmp)
                    }
                }
            } catch (_: Exception) {
                views.setTextViewText(R.id.widget_workout, "GymApp")
            }

            val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            val open = Intent(context, MainActivity::class.java).apply {
                this.flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            views.setOnClickPendingIntent(R.id.widget_root, PendingIntent.getActivity(context, 0, open, flags))
            val start = Intent(context, MainActivity::class.java).apply {
                action = "com.gianmarco.gym_app.START_WORKOUT"
                this.flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            views.setOnClickPendingIntent(R.id.widget_start_btn, PendingIntent.getActivity(context, 2, start, flags))
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }
}
