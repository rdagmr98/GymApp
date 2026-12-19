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
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.RectF
import android.os.Build
import android.os.Bundle
import android.util.Log
import android.util.SizeF
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.RemoteViews
import org.json.JSONArray
import java.io.ByteArrayOutputStream
import java.io.File

class GymWidgetProvider : AppWidgetProvider() {

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == PREVIEW) preview(context) else super.onReceive(context, intent)
    }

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

        // Badge dello streak: riga «in riga» (1-7) e le due righe della forma impilata (8-14, 15-17), vedi widget_streak.xml.
        private val badgeRows = arrayOf(
            intArrayOf(R.id.widget_badge_1, R.id.widget_badge_2, R.id.widget_badge_3, R.id.widget_badge_4,
                R.id.widget_badge_5, R.id.widget_badge_6, R.id.widget_badge_7),
            intArrayOf(R.id.widget_badge_8, R.id.widget_badge_9, R.id.widget_badge_10, R.id.widget_badge_11,
                R.id.widget_badge_12, R.id.widget_badge_13, R.id.widget_badge_14),
            intArrayOf(R.id.widget_badge_15, R.id.widget_badge_16, R.id.widget_badge_17)
        )

        // GIF in riga (layout orizzontali) e griglia 3x3 del formato stretto (stessi id, più il nono).
        private val thumbIds = intArrayOf(
            R.id.widget_thumb_1, R.id.widget_thumb_2, R.id.widget_thumb_3,
            R.id.widget_thumb_4, R.id.widget_thumb_5, R.id.widget_thumb_6,
            R.id.widget_thumb_7, R.id.widget_thumb_8, R.id.widget_thumb_9
        )
        private val rowIds = intArrayOf(R.id.widget_trow_1, R.id.widget_trow_2, R.id.widget_trow_3)

        private const val PREVIEW = "com.gianmarco.gym_app.WIDGET_PREVIEW"

        /**
         * Fotogrammi di una GIF (webp animato fra gli asset Flutter) come riquadri [px] su bianco, con la durata in ms.
         * Android non espone i fotogrammi dei webp: si leggono i chunk ANMF del RIFF, ognuno diventa un webp a sé
         * (VP8X con alfa se c'è ALPH), si decodifica e si ricompone sulla tela con fusione e cancellazione indicate.
         * [all] = false: solo il primo fotogramma.
         */
        private fun frames(context: Context, path: String, px: Int, all: Boolean): List<Pair<Bitmap, Int>> = try {
            val b = context.assets.open("flutter_assets/$path").use { it.readBytes() }
            fun u24(o: Int) = (b[o].toInt() and 255) or ((b[o + 1].toInt() and 255) shl 8) or ((b[o + 2].toInt() and 255) shl 16)
            fun u32(o: Int) = u24(o) or ((b[o + 3].toInt() and 255) shl 24)
            fun tag(o: Int) = String(b, o, 4, Charsets.ISO_8859_1)
            var cw = 0
            var ch = 0
            val anmf = mutableListOf<Int>()
            var o = 12
            while (o + 8 <= b.size) {
                val n = u32(o + 4)
                when (tag(o)) {
                    "VP8X" -> { cw = u24(o + 12) + 1; ch = u24(o + 15) + 1 }
                    "ANMF" -> anmf += o + 8
                }
                o += 8 + n + (n and 1)
            }
            if (anmf.isEmpty()) listOfNotNull(BitmapFactory.decodeByteArray(b, 0, b.size)?.let { tile(it, px) to 1000 })
            else {
                val tela = Bitmap.createBitmap(cw, ch, Bitmap.Config.ARGB_8888)
                val c = Canvas(tela)
                val replace = Paint().apply { xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC) }
                val clear = Paint().apply { xfermode = PorterDuffXfermode(PorterDuff.Mode.CLEAR) }
                (if (all) anmf else anmf.take(1)).map { p ->
                    val x = u24(p) * 2f
                    val y = u24(p + 3) * 2f
                    val w = u24(p + 6) + 1
                    val h = u24(p + 9) + 1
                    val flags = b[p + 15].toInt()
                    val data = b.copyOfRange(p + 16, p + u32(p - 4))
                    val one = webp(data, w, h, tag(p + 16) == "ALPH")
                    BitmapFactory.decodeByteArray(one, 0, one.size)?.let { c.drawBitmap(it, x, y, if (flags and 2 != 0) replace else null) }
                    val frame = tile(tela, px) to u24(p + 12)
                    if (flags and 1 != 0) c.drawRect(x, y, x + w, y + h, clear)
                    frame
                }
            }
        } catch (_: Exception) { emptyList() }

        /** Webp a sé con i chunk di un fotogramma; con l'alfa serve l'intestazione estesa VP8X. */
        private fun webp(data: ByteArray, w: Int, h: Int, alpha: Boolean): ByteArray {
            val out = ByteArrayOutputStream(data.size + 30)
            fun le(v: Int, n: Int) { for (i in 0 until n) out.write((v shr (8 * i)) and 255) }
            out.write("RIFF".toByteArray())
            le(4 + data.size + (if (alpha) 18 else 0), 4)
            out.write("WEBP".toByteArray())
            if (alpha) { out.write("VP8X".toByteArray()); le(10, 4); le(0x10, 4); le(w - 1, 3); le(h - 1, 3) }
            out.write(data)
            return out.toByteArray()
        }

        /** Fotogramma su riquadro bianco (gli angoli li arrotonda lo sfondo della miniatura). RGB_565: metà memoria, l'alfa non serve. */
        private fun tile(src: Bitmap, px: Int): Bitmap {
            val out = Bitmap.createBitmap(px, px, Bitmap.Config.RGB_565)
            val c = Canvas(out)
            c.drawColor(Color.WHITE)
            val s = px * 0.9f / maxOf(src.width, src.height)
            val w = src.width * s
            val h = src.height * s
            c.drawBitmap(src, null, RectF((px - w) / 2, (px - h) / 2, (px + w) / 2, (px + h) / 2), Paint(Paint.FILTER_BITMAP_FLAG))
            return out
        }

        /** GIF di oggi decodificate solo quando un formato le mostra e condivise fra i formati (stessa Bitmap = una copia sola). */
        private class Gifs(val context: Context, val paths: List<String>, val px: Int, val animate: Boolean) {
            private val cache = HashMap<Int, List<Pair<Bitmap, Int>>>()
            val size get() = paths.size
            operator fun get(i: Int) = cache.getOrPut(i) { frames(context, paths[i], px, animate) }
        }

        private fun gifs(context: Context, prefs: SharedPreferences, animate: Boolean) = Gifs(context,
            jsonList(prefs, "flutter.widget_next_gifs").take(8),
            minOf(180, (72 * context.resources.displayMetrics.density).toInt()), animate)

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
            try {
                appWidgetManager.updateAppWidget(widgetId, views(context, appWidgetManager, widgetId, true))
            } catch (_: Exception) {
                // Troppi fotogrammi per la memoria concessa ai widget: GIF ferme sul primo fotogramma.
                appWidgetManager.updateAppWidget(widgetId, views(context, appWidgetManager, widgetId, false))
            }
        }

        private fun views(context: Context, appWidgetManager: AppWidgetManager, widgetId: Int, animate: Boolean): RemoteViews {
            val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val o = appWidgetManager.getAppWidgetOptions(widgetId)
            return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                // Misure esatte del widget (una per orientamento/schermo, Samsung le passa): ogni formato è disegnato su misura.
                @Suppress("DEPRECATION")
                val exact = o.getParcelableArrayList<SizeF>(AppWidgetManager.OPTION_APPWIDGET_SIZES)?.takeIf { it.isNotEmpty() }
                val sizes = (exact ?: fallbackSizes).distinct().take(16)
                // Con le misure di riserva (tanti formati) GIF ferme: ogni fotogramma moltiplica le viste spedite al launcher.
                val gifs = gifs(context, prefs, animate && exact != null && sizes.size <= 4)
                RemoteViews(sizes.associateWith { build(context, prefs, it.width, it.height, gifs) })
            } else {
                // Prima di Android 12 niente layout per misura: si usa la dimensione minima, che non taglia mai.
                build(context, prefs,
                    o.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 250).toFloat(),
                    o.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 130).toFloat(), gifs(context, prefs, animate))
            }
        }

        /**
         * ponytail: anteprima di sviluppo di tutti i formati in un PNG, con i dati veri dell'app (più i fotogrammi della prima GIF):
         * adb shell am broadcast -n com.gianmarco.gym_app/.GymWidgetProvider -a com.gianmarco.gym_app.WIDGET_PREVIEW
         * adb pull /sdcard/Android/data/com.gianmarco.gym_app/files/widget_preview.png
         */
        private fun preview(context: Context) {
            val sizes = listOf(80f to 110f, 80f to 250f, 80f to 401f, 165f to 110f, 230f to 110f, 362f to 110f, 424f to 160f,
                165f to 250f, 200f to 250f, 250f to 250f, 330f to 250f, 424f to 250f,
                165f to 401f, 225f to 401f, 280f to 401f, 330f to 401f, 424f to 385f,
                165f to 614f, 330f to 614f, 424f to 614f,
                // Xiaomi a celle piccole (1x1, 1x2, 2x2, 3x1, 3x2), anche senza GIF (esercizi fuori catalogo).
                57f to 73f, 57f to 165f, 150f to 165f, 242f to 73f, 242f to 165f,
                -57f to 73f, -57f to 165f, -150f to 165f, -242f to 73f, -242f to 165f)
            val d = context.resources.displayMetrics.density
            val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val t0 = System.currentTimeMillis()
            val anim = gifs(context, prefs, true)
            for (i in 0 until anim.size) anim[i]
            Log.i("GymWidget", "decodifica ${anim.size} GIF animate: ${System.currentTimeMillis() - t0} ms, ${(0 until anim.size).sumOf { anim[it].size }} fotogrammi")
            val gifs = gifs(context, prefs, false)
            val none = Gifs(context, emptyList(), 1, false)
            val g = (24 * d).toInt()
            val maxW = (1100 * d).toInt()
            var x = g
            var y = g
            var rowH = 0
            // Larghezza negativa = stessa misura senza GIF.
            val pos = sizes.map { (sw, h) ->
                val w = kotlin.math.abs(sw)
                if (x + w * d > maxW) { x = g; y += rowH + g; rowH = 0 }
                Triple(x, y, sw to h).also { x += (w * d).toInt() + g; rowH = maxOf(rowH, (h * d).toInt()) }
            }
            val strip = anim.takeIf { it.size > 0 }?.get(0).orEmpty()
            val fs = (60 * d).toInt()
            val out = Bitmap.createBitmap(maxW + g, y + rowH + 2 * g + fs * ((strip.size + 15) / 16), Bitmap.Config.ARGB_8888)
            val c = Canvas(out)
            c.drawColor(0xFF3A3F47.toInt())
            val label = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE; textSize = 12 * d }
            val parent = FrameLayout(context)
            for ((px, py, s0) in pos) {
                val s = kotlin.math.abs(s0.first) to s0.second
                val view = build(context, prefs, s.first, s.second, if (s0.first < 0) none else gifs).apply(context, parent)
                val wpx = (s.first * d).toInt()
                val hpx = (s.second * d).toInt()
                view.measure(View.MeasureSpec.makeMeasureSpec(wpx, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(hpx, View.MeasureSpec.EXACTLY))
                view.layout(0, 0, wpx, hpx)
                c.drawText("${s.first.toInt()}x${s.second.toInt()}${if (s0.first < 0) " no GIF" else ""}", px.toFloat(), py - 6 * d, label)
                c.save()
                c.translate(px.toFloat(), py.toFloat())
                view.draw(c)
                c.restore()
            }
            strip.forEachIndexed { i, (bmp, ms) ->
                val fx = g + (i % 16) * (fs + 4)
                val fy = y + rowH + g + (i / 16) * fs
                c.drawBitmap(bmp, null, RectF(fx.toFloat(), fy.toFloat(), (fx + fs).toFloat() - 8, (fy + fs).toFloat() - 8), null)
                c.drawText("$ms", fx.toFloat(), fy + fs.toFloat(), label)
            }
            File(context.getExternalFilesDir(null), "widget_preview.png").outputStream().use { out.compress(Bitmap.CompressFormat.PNG, 100, it) }
        }

        /**
         * Rimpicciolendo (scelta dell'utente) sparisce prima lo streak, poi le GIF, poi muscolo e nome;
         * nel formato più piccolo restano la GIF del primo esercizio e il play (largo una colonna: GIF sopra, play sotto).
         * - una riga di celle: muscolo, nome, GIF se la larghezza avanza, play (sotto 300 dp solo GIF e play);
         * - stretto (sotto 300 dp, da due righe, o più alto che largo): solo immagini impilate, streak (da tre righe), muscolo col play sopra, griglia di GIF;
         * - circa due righe (anche le due righe basse delle celle piccole Xiaomi): riga principale e GIF, con lo streak accanto alle GIF se c'è larghezza;
         * - da circa tre righe: streak grande con i badge distribuiti, riga principale, GIF.
         * Tutti i lati crescono con lo spazio, così nei formati grandi niente resta minuscolo.
         */
        private fun build(context: Context, prefs: SharedPreferences, w: Float, h: Float, gifs: Gifs): RemoteViews {
            val pad = (minOf(w, h) * 0.06f).coerceIn(8f, 16f)
            val iw = w - 2 * pad
            val ih = h - 2 * pad
            val layout = when {
                w < 110f -> R.layout.gym_widget_col
                h < 170f -> when {
                    w < 230f -> R.layout.gym_widget_tiny
                    // Due righe di celle piccole (Xiaomi 3x2, 242x165): la riga stretta lascerebbe solo GIF e play, qui stanno nome e GIF.
                    ih >= 120f && iw < 280f -> R.layout.gym_widget
                    else -> R.layout.gym_widget_row
                }
                // Anche i formati più alti che larghi: il layout a righe lascerebbe bande vuote (la riga principale non supera il 30% della larghezza).
                w < 300f || ih >= 300f && iw < ih * 0.9f -> R.layout.gym_widget_tall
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
                v.setImageViewResource(R.id.widget_muscle, muscle)
                when (layout) {
                    R.layout.gym_widget_tiny, R.layout.gym_widget_col -> {
                        // Una colonna: GIF sopra e play sotto; una riga bassa: GIF e play affiancati.
                        val col = layout == R.layout.gym_widget_col
                        var play = (if (col) minOf(iw * 0.8f, ih * 0.4f) else ih * 0.55f).coerceIn(36f, 64f)
                        val side = if (col) minOf(iw, ih - play - 10f) else minOf(ih, iw - play - 10f)
                        if (side >= 36f) image(v, context, gifs, muscle, side)
                        else {
                            // Una cella sola (Xiaomi 1x1): l'immagine verrebbe un francobollo, resta il play al centro.
                            v.setViewVisibility(R.id.widget_thumb_1, View.GONE)
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S)
                                v.setViewLayoutMargin(R.id.widget_start_btn, if (col) RemoteViews.MARGIN_TOP else RemoteViews.MARGIN_START, 0f, TypedValue.COMPLEX_UNIT_DIP)
                            play = minOf(iw, ih, 64f)
                        }
                        playButton(v, play)
                        return finish(context, v)
                    }
                    R.layout.gym_widget_tall -> {
                        // Niente testo: da tre righe lo streak in cima, poi il muscolo di oggi col play sopra e la griglia di GIF.
                        val withStreak = ih >= 300f
                        val s = if (withStreak) (ih * 0.22f).coerceIn(64f, 120f) else 0f
                        val rest = ih - if (withStreak) s + 10f else 0f
                        var m = minOf(iw, rest * 0.48f)
                        val (k, cols, t) = grid(gifs.size, iw, rest - m - 10f)
                        if (k == 0) m = minOf(iw, rest)
                        val rows = if (k > 0) (k + cols - 1) / cols else 0
                        val gh = if (k > 0) rows * t + (rows - 1) * GAP else 0f
                        // Lo spazio che avanza va negli stacchi fra i blocchi (fino a 24 dp), il resto ai bordi.
                        val gaps = (if (withStreak) 1 else 0) + (if (k > 0) 1 else 0)
                        val gap = if (gaps == 0) 0f else ((ih - s - m - gh) / gaps).coerceIn(8f, 24f)
                        if (withStreak) streak(v, prefs, iw, s) else v.setViewVisibility(R.id.widget_streak_bar, View.GONE)
                        v.box(R.id.widget_main, m)
                        v.top(R.id.widget_main, if (withStreak) gap else 0f)
                        playButton(v, (m * 0.34f).coerceIn(36f, 64f))
                        v.top(R.id.widget_thumbs, gap)
                        v.setViewVisibility(R.id.widget_thumbs, if (k > 0) View.VISIBLE else View.GONE)
                        for (r in rowIds.indices) {
                            v.setViewVisibility(rowIds[r], if (r * cols < k) View.VISIBLE else View.GONE)
                            for (col in 0 until 3) {
                                val i = r * cols + col
                                if (col >= cols || i >= k) v.setViewVisibility(thumbIds[r * 3 + col], View.GONE)
                                else thumb(v, context, thumbIds[r * 3 + col], gifs[i], t)
                            }
                        }
                        return finish(context, v)
                    }
                }
                val labels = jsonList(prefs, "flutter.widget_labels")
                v.setTextViewText(R.id.widget_workout, prefs.getString("flutter.widget_next_workout", "—") ?: "—")
                v.setTextColor(R.id.widget_workout, accent)
                val last = lastLabel(prefs.getString("flutter.widget_next_last", "")?.toLongOrNull(), labels)
                v.setTextViewText(R.id.widget_last, last)
                // Senza etichetta la riga vuota spingerebbe il nome in alto.
                if (last.isEmpty()) v.setViewVisibility(R.id.widget_last, View.GONE)

                when (layout) {
                    R.layout.gym_widget_row -> {
                        // GIF fra nome e play solo se al nome restano almeno 120 dp.
                        val play = (ih * 0.6f).coerceIn(36f, 72f)
                        if (iw < 280f) {
                            // Stretto: niente testo, le GIF di oggi (senza GIF l'immagine del muscolo, come negli altri formati stretti) e il play al centro.
                            val (k, t) = fit(gifs.size, ih * 0.85f, iw - play - 8f)
                            showThumbs(v, context, gifs, k, t)
                            if (k == 0) {
                                v.setViewVisibility(R.id.widget_thumbs, View.VISIBLE)
                                image(v, context, gifs, muscle, minOf(ih * 0.85f, iw - play - 8f))
                            }
                            v.setViewVisibility(R.id.widget_text, View.GONE)
                            v.setViewVisibility(R.id.widget_muscle, View.GONE)
                            v.setInt(R.id.widget_root, "setGravity", Gravity.CENTER)
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S)
                                v.setViewLayoutMargin(R.id.widget_thumbs, RemoteViews.MARGIN_START, 0f, TypedValue.COMPLEX_UNIT_DIP)
                            playButton(v, play)
                            return finish(context, v)
                        }
                        val room = iw - play - 8f - minOf(ih, iw * 0.3f) - 12f - 120f - 8f
                        val (k, t) = fit(gifs.size, ih * 0.85f, room)
                        showThumbs(v, context, gifs, k, t)
                        mainRow(v, ih, iw, if (k > 0) k * t + (k - 1) * GAP + 8f else 0f)
                    }
                    R.layout.gym_widget -> {
                        val maxT = minOf(ih * 0.42f, 130f)
                        var (k, t) = fit(gifs.size, maxT, iw)
                        // Streak accanto alle GIF solo se c'è larghezza e non costa nessuna GIF.
                        var streakW = 0f
                        if (k > 0 && iw >= 330f) {
                            val (k2, t2) = fit(gifs.size, maxT, iw - (iw * 0.3f).coerceIn(110f, 170f) - 8f)
                            if (k2 == k) { t = t2; streakW = iw - k * t - (k - 1) * GAP - 8f }
                        }
                        showThumbs(v, context, gifs, k, t)
                        val bottom = when {
                            k == 0 -> (ih * 0.3f).coerceIn(40f, 72f).also {
                                streak(v, prefs, iw, it)
                                // Da solo lo streak occupa tutta la riga, senza lo stacco riservato alle GIF.
                                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S)
                                    v.setViewLayoutMargin(R.id.widget_streak_bar, RemoteViews.MARGIN_END, 0f, TypedValue.COMPLEX_UNIT_DIP)
                            }
                            streakW > 0f -> t.also { streak(v, prefs, streakW, it) }
                            else -> t.also { v.setViewVisibility(R.id.widget_streak_bar, View.GONE) }
                        }
                        val gap = (ih * 0.05f).coerceIn(8f, 14f)
                        v.top(R.id.widget_bottom, gap)
                        mainRow(v, minOf(ih - bottom - gap, 170f), iw)
                    }
                    else -> {
                        val s = (ih * 0.24f).coerceIn(60f, 120f)
                        val (k, t) = fit(gifs.size, minOf(ih * 0.27f, 150f), iw)
                        showThumbs(v, context, gifs, k, t)
                        streak(v, prefs, iw, s)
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

        /** Griglia fino a 3x3 del formato stretto: quante più GIF possibile di almeno 44 dp, al lato più grande (fino a 110). */
        private fun grid(n: Int, iw: Float, room: Float): Triple<Int, Int, Float> {
            for (k in n downTo 1) {
                var best = Triple(0, 0, 0f)
                for (cols in 1..minOf(3, k)) {
                    val rows = (k + cols - 1) / cols
                    if (rows > 3) continue
                    val t = minOf(110f, (iw - (cols - 1) * GAP) / cols, (room - (rows - 1) * GAP) / rows)
                    if (t > best.third) best = Triple(k, cols, t)
                }
                if (best.third >= 44f) return best
            }
            return Triple(0, 0, 0f)
        }

        /** Immagine di oggi nel primo riquadro, lato [side] dp: la prima GIF o, senza GIF, il muscolo. */
        private fun image(v: RemoteViews, context: Context, gifs: Gifs, muscle: Int, side: Float) {
            if (gifs.size > 0) return thumb(v, context, R.id.widget_thumb_1, gifs[0], side)
            v.setViewVisibility(R.id.widget_thumb_1, View.VISIBLE)
            v.box(R.id.widget_thumb_1, side)
            v.removeAllViews(R.id.widget_thumb_1)
            v.addView(R.id.widget_thumb_1, RemoteViews(context.packageName, R.layout.widget_frame).apply { setImageViewResource(R.id.widget_frame, muscle) })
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

        private fun showThumbs(v: RemoteViews, context: Context, gifs: Gifs, k: Int, t: Float) {
            v.setViewVisibility(R.id.widget_thumbs, if (k > 0) View.VISIBLE else View.GONE)
            for (i in 0 until 8) {
                if (i < k) thumb(v, context, thumbIds[i], gifs[i], t) else v.setViewVisibility(thumbIds[i], View.GONE)
            }
        }

        /** GIF animata di lato [t] dp: un figlio del ViewFlipper per fotogramma, ripetuto per le pause (ogni figlio resta 100 ms). */
        private fun thumb(v: RemoteViews, context: Context, id: Int, frames: List<Pair<Bitmap, Int>>, t: Float) {
            v.setViewVisibility(id, View.VISIBLE)
            v.box(id, t)
            // Il launcher può riapplicare le azioni sulla vista esistente: senza svuotare i fotogrammi si sommerebbero.
            v.removeAllViews(id)
            for ((bmp, ms) in frames) {
                val f = RemoteViews(context.packageName, R.layout.widget_frame)
                f.setImageViewBitmap(R.id.widget_frame, bmp)
                repeat(if (frames.size > 1) maxOf(1, (ms + 50) / 100) else 1) { v.addView(id, f) }
            }
        }

        /**
         * Streak largo [bw] e alto [bh] dp, solo immagini (niente «2/4»): in riga fiamma e numero a sinistra e badge distribuiti,
         * impilato fiamma sopra e badge su una o due righe. Vince la forma con i badge più grandi; sotto i 12 dp diventano segmenti senza icona.
         */
        private fun streak(v: RemoteViews, prefs: SharedPreferences, bw: Float, bh: Float) {
            val n = prefLong(prefs, "flutter.widget_streak", 0L)
            val names = jsonList(prefs, "flutter.widget_session_names").take(7)
            val done = jsonList(prefs, "flutter.widget_done").toSet()
            val cnt = names.size
            v.setViewVisibility(R.id.widget_streak_bar, View.VISIBLE)
            v.box(R.id.widget_streak_bar, null, bh)
            v.setTextViewText(R.id.widget_streak, "🔥 $n")
            for (row in badgeRows) for (id in row) v.setViewVisibility(id, View.GONE)
            val inner = bw - 18f
            // In riga: testo stimato per eccesso, fiamma ~1,7 em più ~0,62 em per cifra.
            val fRow = (bh * 0.46f).coerceIn(15f, 52f)
            val freeRow = inner - fRow * (1.7f + 0.62f * n.toString().length)
            val bRow = if (cnt == 0) 0f else minOf(bh * 0.74f, 72f, (freeRow - (cnt + 1) * 4f) / cnt)
            // Impilato: una riga di badge o due.
            val fCol = (bh * if (cnt == 0) 0.5f else 0.34f).coerceIn(14f, 52f)
            val area = bh - 10f - fCol * 1.25f
            val half = (cnt + 1) / 2
            val b1 = if (cnt == 0) 0f else minOf(area, 72f, (inner - (cnt - 1) * 4f) / cnt)
            val b2 = if (cnt < 2) 0f else minOf((area - 4f) / 2, 72f, (inner - (half - 1) * 4f) / half)
            if (cnt > 0 && bRow >= maxOf(b1, b2)) {
                v.font(R.id.widget_streak, fRow)
                v.setViewVisibility(R.id.widget_badges, View.VISIBLE)
                v.setViewVisibility(R.id.widget_badges_2, View.GONE)
                v.setViewVisibility(R.id.widget_badges_3, View.GONE)
                val seg = bRow < 12f
                val w = if (seg) (freeRow - (cnt + 1) * 3f) / cnt else bRow
                val spread = (freeRow - cnt * w) / (cnt + 1)
                names.forEachIndexed { i, name ->
                    badge(v, badgeRows[0][i], name in done, w, if (seg) maxOf(6f, bh * 0.2f) else w, !seg, spread, if (i == cnt - 1) spread else 0f)
                }
                return
            }
            v.font(R.id.widget_streak, fCol)
            v.setViewVisibility(R.id.widget_badges, View.GONE)
            val two = b2 > b1
            val seg = maxOf(b1, b2) < 12f
            val perRow = if (two && !seg) half else cnt
            v.setViewVisibility(R.id.widget_badges_2, if (cnt > 0) View.VISIBLE else View.GONE)
            v.setViewVisibility(R.id.widget_badges_3, if (two && !seg) View.VISIBLE else View.GONE)
            v.top(R.id.widget_badges_2, 4f)
            v.top(R.id.widget_badges_3, 4f)
            val side = if (two) b2 else b1
            names.forEachIndexed { i, name ->
                val r = if (i < perRow) 1 else 2
                val col = if (r == 1) i else i - perRow
                val w = if (seg) (inner - (cnt - 1) * 3f) / cnt else side
                badge(v, badgeRows[r][col], name in done, w, if (seg) 8f else w, !seg, if (col > 0) (if (seg) 3f else 4f) else 0f, 0f)
            }
        }

        private fun badge(v: RemoteViews, id: Int, done: Boolean, w: Float, h: Float, icon: Boolean, start: Float, end: Float) {
            v.setViewVisibility(id, View.VISIBLE)
            v.box(id, w, h)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                v.setViewLayoutMargin(id, RemoteViews.MARGIN_START, start, TypedValue.COMPLEX_UNIT_DIP)
                v.setViewLayoutMargin(id, RemoteViews.MARGIN_END, end, TypedValue.COMPLEX_UNIT_DIP)
            }
            v.setInt(id, "setBackgroundResource", if (done) R.drawable.widget_badge_done else R.drawable.widget_badge_pending)
            v.setInt(id, "setImageAlpha", if (!icon) 0 else if (done) 255 else 60)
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
