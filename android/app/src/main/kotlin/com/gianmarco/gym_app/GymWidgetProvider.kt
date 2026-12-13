package com.gianmarco.gym_app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.os.Build
import android.os.Bundle
import android.util.SizeF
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

        /** Aggiorna tutti i widget dell'app (allenamento e progressi): li chiama l'app quando cambiano i dati. */
        fun updateAll(context: Context) {
            val m = AppWidgetManager.getInstance(context)
            for (id in m.getAppWidgetIds(ComponentName(context, GymWidgetProvider::class.java))) updateWidget(context, m, id)
            for (id in m.getAppWidgetIds(ComponentName(context, GymProgressWidgetProvider::class.java))) GymProgressWidgetProvider.update(context, m, id)
        }

        // Fasce di dimensione (dp, larghezza x altezza): il launcher sceglie la più vicina che entra,
        // così a ogni ridimensionamento il contenuto si riorganizza invece di tagliarsi.
        private val sizes = listOf(160f, 230f, 330f).flatMap { w -> listOf(90f, 140f, 165f, 200f, 280f).map { SizeF(w, it) } }

        fun updateWidget(context: Context, appWidgetManager: AppWidgetManager, widgetId: Int) {
            val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            // Miniature decodificate una volta sola e condivise fra le fasce.
            val thumbs = jsonList(prefs, "flutter.widget_next_gifs").take(thumbIds.size).mapNotNull { thumb(context, it) }
            val views = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                RemoteViews(sizes.associateWith { build(context, prefs, it.width, it.height, thumbs) })
            } else {
                // Prima di Android 12 niente layout per fascia: si usa la dimensione minima, che non taglia mai.
                val o = appWidgetManager.getAppWidgetOptions(widgetId)
                build(context, prefs,
                    o.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 250).toFloat(),
                    o.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 130).toFloat(), thumbs)
            }
            appWidgetManager.updateAppWidget(widgetId, views)
        }

        private fun build(context: Context, prefs: SharedPreferences, w: Float, h: Float, thumbs: List<Bitmap>): RemoteViews {
            // Rimpicciolendo (scelta dell'utente): sparisce prima lo streak, poi la riga di GIF, poi muscolo e nome;
            // nel formato più piccolo restano la GIF del primo esercizio e il play.
            val layout = when {
                h < 140f -> if (w < 220f) R.layout.gym_widget_tiny else R.layout.gym_widget_row
                h >= 267f && w >= 220f -> R.layout.gym_widget_large
                else -> R.layout.gym_widget
            }
            val large = layout == R.layout.gym_widget_large
            val views = RemoteViews(context.packageName, layout)
            try {
                val accent = prefLong(prefs, "flutter.accent_color", 0xFF00F2FFL).toInt()
                val muscle = muscleDrawable(prefs.getString("flutter.widget_next_muscle", "") ?: "")
                views.setInt(R.id.widget_play_bg, "setColorFilter", accent)
                if (layout == R.layout.gym_widget_tiny) {
                    val first = thumbs.firstOrNull()
                    if (first != null) views.setImageViewBitmap(R.id.widget_thumb_1, first)
                    else views.setImageViewResource(R.id.widget_thumb_1, muscle)
                    return finish(context, views)
                }
                val labels = jsonList(prefs, "flutter.widget_labels")
                val names = jsonList(prefs, "flutter.widget_session_names")
                val done = jsonList(prefs, "flutter.widget_done").toSet()

                views.setTextViewText(R.id.widget_workout, prefs.getString("flutter.widget_next_workout", "—") ?: "—")
                views.setTextColor(R.id.widget_workout, accent)
                views.setTextViewText(R.id.widget_last, lastLabel(prefs.getString("flutter.widget_next_last", "")?.toLongOrNull(), labels))
                views.setImageViewResource(R.id.widget_muscle, muscle)
                // Sotto i 220 dp il muscolo lascerebbe al nome pochi millimetri.
                views.setViewVisibility(R.id.widget_muscle, if (w >= 220f) View.VISIBLE else View.GONE)
                if (layout == R.layout.gym_widget_row) return finish(context, views)

                labels.getOrNull(0)?.let { views.setTextViewText(R.id.widget_title, it) }
                // Altezze in dp dei blocchi, margini compresi: titolo + riga principale 76/117, GIF 60/74, streak 31/44.
                val pad = if (large) 32f else 24f
                val thumbH = if (large) 74f else 60f
                val room = h - pad - (if (large) 117f else 76f)
                val n = if (room >= thumbH) minOf(thumbs.size, ((w - pad + 6f) / thumbH).toInt()) else 0
                views.setViewVisibility(R.id.widget_thumbs, if (n == 0) View.GONE else View.VISIBLE)
                for (i in thumbIds.indices) {
                    if (i < n) views.setImageViewBitmap(thumbIds[i], thumbs[i])
                    else views.setViewVisibility(thumbIds[i], View.GONE)
                }
                // Streak solo se le GIF ci sono già (o non ce ne sono da mostrare) e resta posto.
                val streak = (n > 0 || thumbs.isEmpty()) && room - (if (n > 0) thumbH else 0f) >= (if (large) 44f else 31f)
                views.setViewVisibility(R.id.widget_streak_bar, if (streak) View.VISIBLE else View.GONE)
                if (!streak) return finish(context, views)
                views.setTextViewText(R.id.widget_streak, "🔥 ${prefLong(prefs, "flutter.widget_streak", 0L)}")
                // Badge come nella Home (fatti = cornice arancio, da fare = grigio spento) se ci stanno tutti,
                // altrimenti il conteggio «2/4»: mostrarne solo alcuni sarebbe fuorviante.
                val streakW = if (large) 90f else 64f
                val badgeW = if (large) 34f else 25f
                val shown = names.take(badgeIds.size)
                val fit = shown.size * badgeW <= w - pad - 22f - streakW
                views.setViewVisibility(R.id.widget_done_count, if (fit) View.GONE else View.VISIBLE)
                views.setTextViewText(R.id.widget_done_count, "${shown.count { it in done }}/${shown.size}")
                for (i in badgeIds.indices) {
                    val id = badgeIds[i]
                    val name = shown.getOrNull(i)
                    if (name == null || !fit) { views.setViewVisibility(id, View.GONE); continue }
                    val isDone = name in done
                    views.setViewVisibility(id, View.VISIBLE)
                    views.setInt(id, "setBackgroundResource", if (isDone) R.drawable.widget_badge_done else R.drawable.widget_badge_pending)
                    views.setInt(id, "setImageAlpha", if (isDone) 255 else 60)
                }
            } catch (_: Exception) {
                views.setTextViewText(R.id.widget_workout, "GymApp")
            }
            return finish(context, views)
        }

        private fun finish(context: Context, views: RemoteViews): RemoteViews {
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
            return views
        }
    }
}
