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
import android.util.TypedValue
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
            R.id.widget_thumb_4, R.id.widget_thumb_5, R.id.widget_thumb_6,
            R.id.widget_thumb_7, R.id.widget_thumb_8
        )

        /** Primo fotogramma della GIF (asset Flutter) su riquadro bianco arrotondato, come le miniature della Home. */
        private fun thumb(context: Context, path: String, px: Int = 200): Bitmap? = try {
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

        // Fasce di riserva quando il launcher non comunica le misure reali (prima di aggiungerlo o launcher vecchi).
        private val fallbackSizes = listOf(160f, 230f, 330f).flatMap { w -> listOf(90f, 140f, 165f, 200f, 280f).map { SizeF(w, it) } }

        private const val GAP = 6f // dp fra le miniature

        // Lati e margini in dp: le API di layout per RemoteViews esistono da Android 12, prima restano i valori dell'XML.
        private fun RemoteViews.box(id: Int, w: Float?, h: Float? = w) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
            if (w != null) setViewLayoutWidth(id, w, TypedValue.COMPLEX_UNIT_DIP)
            if (h != null) setViewLayoutHeight(id, h, TypedValue.COMPLEX_UNIT_DIP)
        }

        private fun RemoteViews.top(id: Int, dp: Float) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) setViewLayoutMargin(id, RemoteViews.MARGIN_TOP, dp, TypedValue.COMPLEX_UNIT_DIP)
        }

        private fun RemoteViews.font(id: Int, dp: Float) = setTextViewTextSize(id, TypedValue.COMPLEX_UNIT_DIP, dp)

        /** Quante GIF (al massimo [n]) stanno in [room] dp e di che lato, senza scendere sotto 44 dp: prima tutte, poi una in meno. */
        private fun fit(n: Int, maxT: Float, room: Float): Pair<Int, Float> {
            for (k in n downTo 1) {
                val t = minOf(maxT, (room - (k - 1) * GAP) / k)
                if (t >= 44f) return k to t
            }
            return 0 to 0f
        }

        fun updateWidget(context: Context, appWidgetManager: AppWidgetManager, widgetId: Int) {
            val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            // Miniature decodificate una volta sola e condivise fra le misure.
            val thumbs = jsonList(prefs, "flutter.widget_next_gifs").take(thumbIds.size).mapNotNull { thumb(context, it) }
            val o = appWidgetManager.getAppWidgetOptions(widgetId)
            val views = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                // Misure esatte del widget (una per orientamento/schermo, Samsung le passa): ogni formato è disegnato su misura.
                @Suppress("DEPRECATION")
                val exact = o.getParcelableArrayList<SizeF>(AppWidgetManager.OPTION_APPWIDGET_SIZES)
                val sizes = (exact?.takeIf { it.isNotEmpty() } ?: fallbackSizes).distinct().take(16)
                RemoteViews(sizes.associateWith { build(context, prefs, it.width, it.height, thumbs) })
            } else {
                // Prima di Android 12 niente layout per misura: si usa la dimensione minima, che non taglia mai.
                build(context, prefs,
                    o.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 250).toFloat(),
                    o.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 130).toFloat(), thumbs)
            }
            appWidgetManager.updateAppWidget(widgetId, views)
        }

        /**
         * Rimpicciolendo (scelta dell'utente) sparisce prima lo streak, poi le GIF, poi muscolo e nome;
         * nel formato più piccolo restano la GIF del primo esercizio e il play.
         * - una riga di celle: muscolo, nome, GIF se la larghezza avanza, play (sotto 230 dp: GIF + play);
         * - circa due righe: due blocchi, riga principale e GIF, con lo streak accanto alle GIF se c'è larghezza;
         * - da circa tre righe: streak grande con i badge distribuiti, riga principale, GIF (niente titolo).
         * Tutti i lati crescono con lo spazio, così nei formati grandi niente resta minuscolo.
         */
        private fun build(context: Context, prefs: SharedPreferences, w: Float, h: Float, thumbs: List<Bitmap>): RemoteViews {
            val pad = (minOf(w, h) * 0.06f).coerceIn(8f, 16f)
            val iw = w - 2 * pad
            val ih = h - 2 * pad
            val layout = when {
                h < 170f -> if (w < 230f) R.layout.gym_widget_tiny else R.layout.gym_widget_row
                ih >= 300f -> R.layout.gym_widget_large
                else -> R.layout.gym_widget
            }
            val v = RemoteViews(context.packageName, layout)
            val px = (pad * context.resources.displayMetrics.density).toInt()
            v.setViewPadding(R.id.widget_root, px, px, px, px)
            try {
                val accent = prefLong(prefs, "flutter.accent_color", 0xFF00F2FFL).toInt()
                val muscle = muscleDrawable(prefs.getString("flutter.widget_next_muscle", "") ?: "")
                v.setInt(R.id.widget_play_bg, "setColorFilter", accent)
                if (layout == R.layout.gym_widget_tiny) {
                    val play = (ih * 0.55f).coerceIn(36f, 64f)
                    playButton(v, play)
                    v.box(R.id.widget_thumb_1, minOf(ih, iw - play - 10f))
                    val first = thumbs.firstOrNull()
                    if (first != null) v.setImageViewBitmap(R.id.widget_thumb_1, first)
                    else v.setImageViewResource(R.id.widget_thumb_1, muscle)
                    return finish(context, v)
                }
                val labels = jsonList(prefs, "flutter.widget_labels")
                v.setTextViewText(R.id.widget_workout, prefs.getString("flutter.widget_next_workout", "—") ?: "—")
                v.setTextColor(R.id.widget_workout, accent)
                v.setTextViewText(R.id.widget_last, lastLabel(prefs.getString("flutter.widget_next_last", "")?.toLongOrNull(), labels))
                v.setImageViewResource(R.id.widget_muscle, muscle)

                when (layout) {
                    R.layout.gym_widget_row -> {
                        // GIF fra nome e play solo se al nome restano almeno 120 dp.
                        val play = (ih * 0.6f).coerceIn(36f, 72f)
                        val room = iw - play - 8f - minOf(ih, iw * 0.3f) - 12f - 120f - 8f
                        val (k, t) = fit(thumbs.size, ih * 0.85f, room)
                        showThumbs(v, thumbs, k, t)
                        mainRow(v, ih, iw, if (k > 0) k * t + (k - 1) * GAP + 8f else 0f)
                    }
                    R.layout.gym_widget -> {
                        val maxT = minOf(ih * 0.42f, 130f)
                        var (k, t) = fit(thumbs.size, maxT, iw)
                        // Streak accanto alle GIF solo se c'è larghezza e non costa nessuna GIF.
                        var streakW = 0f
                        if (k > 0 && iw >= 330f) {
                            val (k2, t2) = fit(thumbs.size, maxT, iw - (iw * 0.3f).coerceIn(110f, 170f) - 8f)
                            if (k2 == k) { t = t2; streakW = iw - k * t - (k - 1) * GAP - 8f }
                        }
                        showThumbs(v, thumbs, k, t)
                        val bottom = when {
                            k == 0 -> (ih * 0.3f).coerceIn(40f, 72f).also {
                                streakBar(v, prefs, iw, it)
                                // Da solo lo streak occupa tutta la riga, senza lo stacco riservato alle GIF.
                                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S)
                                    v.setViewLayoutMargin(R.id.widget_streak_bar, RemoteViews.MARGIN_END, 0f, TypedValue.COMPLEX_UNIT_DIP)
                            }
                            streakW > 0f -> t.also { streakBar(v, prefs, streakW, it) }
                            else -> t.also { v.setViewVisibility(R.id.widget_streak_bar, View.GONE) }
                        }
                        val gap = (ih * 0.05f).coerceIn(8f, 14f)
                        v.top(R.id.widget_bottom, gap)
                        mainRow(v, minOf(ih - bottom - gap, 170f), iw)
                    }
                    else -> {
                        // Niente titolo «Allenamento di oggi» (scelta dell'utente): quello spazio va allo streak.
                        val s = (ih * 0.24f).coerceIn(60f, 120f)
                        val (k, t) = fit(thumbs.size, minOf(ih * 0.27f, 150f), iw)
                        showThumbs(v, thumbs, k, t)
                        streakBar(v, prefs, iw, s)
                        var gap = 12f
                        var m = ih - s - gap - (if (k > 0) t + gap else 0f)
                        // Lo spazio che avanza oltre una riga principale già grande va negli stacchi fra i blocchi.
                        if (m > 170f) { gap += (m - 170f) / (if (k > 0) 2 else 1); m = 170f }
                        v.top(R.id.widget_main, gap)
                        v.top(R.id.widget_thumbs, gap)
                        mainRow(v, m, iw)
                    }
                }
            } catch (_: Exception) {
                v.setTextViewText(R.id.widget_workout, "GymApp")
            }
            return finish(context, v)
        }

        private fun playButton(v: RemoteViews, size: Float) {
            v.box(R.id.widget_start_btn, size)
            v.box(R.id.widget_play_icon, size * 0.54f)
        }

        /** Muscolo, nome, giorni fa e play alti [m] dp; [reserved] = larghezza già presa dalle GIF in riga. */
        private fun mainRow(v: RemoteViews, m: Float, iw: Float, reserved: Float = 0f) {
            v.box(R.id.widget_main, null, m)
            val play = minOf((m * 0.6f).coerceIn(36f, 76f), iw * 0.3f)
            playButton(v, play)
            val mus = minOf(m, iw * 0.3f)
            // Il muscolo solo se al nome restano almeno 110 dp.
            val showMus = iw - reserved - play - 8f - mus - 12f >= 110f
            v.setViewVisibility(R.id.widget_muscle, if (showMus) View.VISIBLE else View.GONE)
            v.box(R.id.widget_muscle, mus)
            val nameH = (m * 0.4f).coerceIn(20f, 52f)
            v.box(R.id.widget_workout, null, nameH)
            v.font(R.id.widget_last, (nameH * 0.42f).coerceIn(11f, 20f))
        }

        private fun showThumbs(v: RemoteViews, thumbs: List<Bitmap>, k: Int, t: Float) {
            v.setViewVisibility(R.id.widget_thumbs, if (k > 0) View.VISIBLE else View.GONE)
            for (i in thumbIds.indices) {
                if (i >= k) { v.setViewVisibility(thumbIds[i], View.GONE); continue }
                v.setViewVisibility(thumbIds[i], View.VISIBLE)
                v.setImageViewBitmap(thumbIds[i], thumbs[i])
                v.box(thumbIds[i], t)
            }
        }

        /** Streak alto [barH] dp e largo [barW] dp: badge come nella Home se ci stanno tutti, altrimenti il conteggio «2/4». */
        private fun streakBar(v: RemoteViews, prefs: SharedPreferences, barW: Float, barH: Float) {
            val n = prefLong(prefs, "flutter.widget_streak", 0L)
            v.setViewVisibility(R.id.widget_streak_bar, View.VISIBLE)
            v.box(R.id.widget_streak_bar, null, barH)
            val f = (barH * 0.46f).coerceIn(15f, 52f)
            v.font(R.id.widget_streak, f)
            v.setTextViewText(R.id.widget_streak, "🔥 $n")
            val names = jsonList(prefs, "flutter.widget_session_names").take(badgeIds.size)
            val done = jsonList(prefs, "flutter.widget_done").toSet()
            // Larghezza del testo stimata (per eccesso): fiamma ~1,7 em più ~0,62 em per cifra; 22 dp di padding.
            val free = barW - 22f - f * (1.7f + 0.62f * n.toString().length)
            // Badge grandi quanto permette la striscia, poi distribuiti con stacchi uguali su tutto lo spazio libero.
            val bs = if (names.isEmpty()) 0f else minOf(barH * 0.74f, 72f, (free - (names.size + 1) * 4f) / names.size)
            val all = names.isNotEmpty() && bs >= 18f
            val spread = if (all) (free - names.size * bs) / (names.size + 1) else 4f
            v.font(R.id.widget_done_count, f * 0.72f)
            v.setViewVisibility(R.id.widget_done_count, if (all || names.isEmpty()) View.GONE else View.VISIBLE)
            v.setTextViewText(R.id.widget_done_count, "${names.count { it in done }}/${names.size}")
            for (i in badgeIds.indices) {
                val id = badgeIds[i]
                val name = names.getOrNull(i)
                if (name == null || !all) { v.setViewVisibility(id, View.GONE); continue }
                val isDone = name in done
                v.setViewVisibility(id, View.VISIBLE)
                v.box(id, bs)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    v.setViewLayoutMargin(id, RemoteViews.MARGIN_START, spread, TypedValue.COMPLEX_UNIT_DIP)
                    v.setViewLayoutMargin(id, RemoteViews.MARGIN_END, if (i == names.size - 1) spread else 0f, TypedValue.COMPLEX_UNIT_DIP)
                }
                v.setInt(id, "setBackgroundResource", if (isDone) R.drawable.widget_badge_done else R.drawable.widget_badge_pending)
                v.setInt(id, "setImageAlpha", if (isDone) 255 else 60)
            }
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
