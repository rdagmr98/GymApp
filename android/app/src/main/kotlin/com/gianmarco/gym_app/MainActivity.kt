package com.gianmarco.gym_app

import android.app.AlarmManager
import android.app.NotificationManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Intent
import android.content.Context
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.ToneGenerator
import java.io.File
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.widget.RemoteViews
import androidx.core.view.WindowCompat
import androidx.core.app.NotificationCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.googlemobileads.GoogleMobileAdsPlugin

fun clearCountdownNotification(context: Context) {
    val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    fun clearNow() {
        nm.cancel(1)
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.M) {
            nm.activeNotifications
                .filter {
                    it.id == 1 || it.notification.channelId == "timer_gym_cd"
                }
                .forEach { active -> nm.cancel(active.id) }
        }
    }
    clearNow()
    Handler(Looper.getMainLooper()).postDelayed({ clearNow() }, 180)
}

class MainActivity : FlutterActivity() {
    private val videoThread = java.util.concurrent.Executors.newSingleThreadExecutor()
    private var cardVideo: CardVideo? = null

    private var workoutNativeAdFactory: WorkoutNativeAdFactory? = null
    private var timerNotificationToken: Long = 0

    private fun handleWorkoutStartIntent(intent: Intent?, warmStart: Boolean = false) {
        if (intent?.action == "com.gianmarco.gym_app.START_WORKOUT") {
            val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            prefs.edit().putString("flutter.widget_start_workout_ts",
                System.currentTimeMillis().toString()).apply()
            // On warm start (onNewIntent), app is already running → signal Flutter directly
            if (warmStart) {
                flutterEngine?.dartExecutor?.binaryMessenger?.let { messenger ->
                    MethodChannel(messenger, "gym_file_reader").invokeMethod("startWorkout", null)
                }
            }
        }
    }

    // Testo di una scheda .workout aperta con "Apri con"/condivisione, letto da Dart con getPendingScheda.
    private var pendingScheda: String? = null

    private fun handleSchedaIntent(intent: Intent?, warmStart: Boolean = false) {
        if (intent?.action != Intent.ACTION_VIEW && intent?.action != Intent.ACTION_SEND) return
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        @Suppress("DEPRECATION")
        val uri = (if (intent.action == Intent.ACTION_SEND)
            intent.getParcelableExtra<android.net.Uri>(Intent.EXTRA_STREAM) else intent.data) ?: return
        val text = try {
            contentResolver.openInputStream(uri)?.use { it.readBytes().toString(Charsets.UTF_8) }
        } catch (e: Exception) { null } ?: return
        pendingScheda = text
        if (warmStart) {
            flutterEngine?.dartExecutor?.binaryMessenger?.let { messenger ->
                MethodChannel(messenger, "gym_file_reader").invokeMethod("openScheda", null)
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // Opt out of edge-to-edge: Flutter content above system nav bar.
        WindowCompat.setDecorFitsSystemWindows(window, true)
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, true)
        handleWorkoutStartIntent(intent)
        handleSchedaIntent(intent)
    }

    override fun onPostResume() {
        super.onPostResume()
        // Flutter embedding may re-enable edge-to-edge after resume — keep opt-out.
        WindowCompat.setDecorFitsSystemWindows(window, true)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleWorkoutStartIntent(intent, warmStart = true)
        handleSchedaIntent(intent, warmStart = true)
    }

    private fun timerFinishedPendingIntent(title: String = "", body: String = "", endAt: Long = 0L): PendingIntent {
        val intent = Intent(this, TimerFinishedReceiver::class.java).apply {
            putExtra("title", title)
            putExtra("body", body)
            putExtra("endAt", endAt)
        }
        return PendingIntent.getBroadcast(
            this,
            1002,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    private fun scheduleTimerFinishedNotification(delayMs: Long, title: String, body: String) {
        val alarmManager = getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val pendingIntent = timerFinishedPendingIntent(title, body, SystemClock.elapsedRealtime() + delayMs.coerceAtLeast(0L))
        alarmManager.cancel(pendingIntent)
        val triggerAt = System.currentTimeMillis() + delayMs.coerceAtLeast(0L)
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.S) {
            if (alarmManager.canScheduleExactAlarms()) {
                alarmManager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, pendingIntent)
            } else {
                // senza permesso anche setAlarmClock lancia SecurityException
                alarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, pendingIntent)
            }
        } else if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.M) {
            alarmManager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, pendingIntent)
        } else {
            alarmManager.setExact(AlarmManager.RTC_WAKEUP, triggerAt, pendingIntent)
        }
    }

    private fun cancelScheduledTimerFinishedNotification() {
        val alarmManager = getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val pendingIntent = timerFinishedPendingIntent()
        alarmManager.cancel(pendingIntent)
        pendingIntent.cancel()
    }

    private fun streakReminderPendingIntent(title: String = "", body: String = ""): PendingIntent {
        val intent = Intent(this, StreakReminderReceiver::class.java).apply {
            putExtra("title", title)
            putExtra("body", body)
        }
        return PendingIntent.getBroadcast(
            this,
            1991,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    private fun scheduleStreakReminderNotification(delayMs: Long, title: String, body: String) {
        val alarmManager = getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val pendingIntent = streakReminderPendingIntent(title, body)
        alarmManager.cancel(pendingIntent)
        val triggerAt = System.currentTimeMillis() + delayMs.coerceAtLeast(0L)
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.S) {
            if (alarmManager.canScheduleExactAlarms()) {
                alarmManager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, pendingIntent)
            } else {
                // senza permesso anche setAlarmClock lancia SecurityException
                alarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, pendingIntent)
            }
        } else if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.M) {
            alarmManager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, pendingIntent)
        } else {
            alarmManager.setExact(AlarmManager.RTC_WAKEUP, triggerAt, pendingIntent)
        }
    }

    private fun cancelScheduledStreakReminderNotification() {
        val alarmManager = getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val pendingIntent = streakReminderPendingIntent()
        alarmManager.cancel(pendingIntent)
        pendingIntent.cancel()
    }

    private fun cancelCountdownNotification() {
        timerNotificationToken += 1
        clearCountdownNotification(this)
    }

    private fun cancelTimerNotifications() {
        timerNotificationToken += 1
        cancelScheduledTimerFinishedNotification()
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        fun clearNow() {
            nm.cancel(0)
            nm.cancel(1)
            nm.cancel(2)
            if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.M) {
                nm.activeNotifications
                    .filter {
                        it.id == 0 ||
                            it.id == 1 ||
                            it.id == 2 ||
                            it.notification.channelId == "timer_gym" ||
                            it.notification.channelId == "timer_gym_alert" ||
                            it.notification.channelId == "timer_gym_cd"
                    }
                    .forEach { active -> nm.cancel(active.id) }
            }
        }
        clearNow()
        Handler(Looper.getMainLooper()).postDelayed({ clearNow() }, 180)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        workoutNativeAdFactory = WorkoutNativeAdFactory(layoutInflater)
        GoogleMobileAdsPlugin.registerNativeAdFactory(
            flutterEngine,
            "workout_native",
            workoutNativeAdFactory!!
        )
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "gym_file_reader")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getPendingScheda" -> {
                        result.success(pendingScheda)
                        pendingScheda = null
                    }
                    "playBeep" -> {
                        try {
                            val durationMs = (call.arguments as? Int) ?: 400
                            val toneMusic = ToneGenerator(AudioManager.STREAM_MUSIC, 100)
                            toneMusic.startTone(ToneGenerator.TONE_CDMA_SOFT_ERROR_LITE, durationMs)
                            Handler(Looper.getMainLooper()).postDelayed({
                                toneMusic.release()
                            }, (durationMs + 300).toLong())
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("BEEP_ERROR", e.message, null)
                        }
                    }
                    "playAlarm" -> {
                        try {
                            @Suppress("UNCHECKED_CAST")
                            val args = call.arguments as Map<String, Any>
                            val type = args["type"] as? String ?: "beep"
                            val path = args["path"] as? String ?: ""
                            val h = Handler(Looper.getMainLooper())
                            // Campanella di app_cliente: dong dong DONG, un ToneGenerator per
                            // rintocco a 0/350/700 ms così le code si sovrappongono.
                            val campanella = {
                                listOf(500, 500, 700).forEachIndexed { i, ms ->
                                    h.postDelayed({
                                        val t = ToneGenerator(AudioManager.STREAM_MUSIC, 100)
                                        t.startTone(ToneGenerator.TONE_CDMA_SOFT_ERROR_LITE, ms)
                                        h.postDelayed({ t.release() }, (ms + 300).toLong())
                                    }, (i * 350).toLong())
                                }
                            }
                            when (type) {
                                "long" -> {
                                    val tone = ToneGenerator(AudioManager.STREAM_MUSIC, 100)
                                    tone.startTone(ToneGenerator.TONE_PROP_BEEP2, 1500)
                                    h.postDelayed({ tone.release() }, 1800)
                                }
                                "triple" -> {
                                    val tone = ToneGenerator(AudioManager.STREAM_MUSIC, 100)
                                    repeat(3) { i ->
                                        h.postDelayed({
                                            tone.startTone(ToneGenerator.TONE_PROP_BEEP, 200)
                                        }, (i * 350).toLong())
                                    }
                                    h.postDelayed({ tone.release() }, 1200)
                                }
                                "custom" -> {
                                    if (path.isNotEmpty() && File(path).exists()) {
                                        val mp = MediaPlayer()
                                        mp.setAudioStreamType(AudioManager.STREAM_MUSIC)
                                        mp.setDataSource(path)
                                        mp.prepare()
                                        mp.setOnCompletionListener { it.release() }
                                        mp.start()
                                    } else {
                                        campanella()
                                    }
                                }
                                else -> {
                                    campanella()
                                }
                            }
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("ALARM_ERROR", e.message, null)
                        }
                    }
                    "showTimerNotification" -> {
                        try {
                            @Suppress("UNCHECKED_CAST")
                            val args = call.arguments as Map<String, Any>
                            val timeStr = args["time"] as String
                            val subtitle = args["subtitle"] as String
                            val channelId = args["channel"] as String
                            val remainingSeconds = (args["remainingSeconds"] as? Number)?.toLong() ?: 0L
                            val token = (args["token"] as? Number)?.toLong() ?: 0L
                            if (token < timerNotificationToken) {
                                result.success(null)
                                return@setMethodCallHandler
                            }
                            timerNotificationToken = token

                            val durationMs = remainingSeconds.coerceAtLeast(0L) * 1000L
                            val chronometerBase = SystemClock.elapsedRealtime() + durationMs

                            // Adaptive text color
                            val nightMode = resources.configuration.uiMode and android.content.res.Configuration.UI_MODE_NIGHT_MASK
                            val isDarkMode = nightMode == android.content.res.Configuration.UI_MODE_NIGHT_YES
                            val textColor = if (isDarkMode) 0xFFFFFFFF.toInt() else 0xFF212121.toInt()

                            // Expanded view (big Chronometer)
                            val bigViews = RemoteViews(packageName, R.layout.notification_timer)
                            bigViews.setTextViewText(R.id.notif_label, subtitle)
                            bigViews.setInt(R.id.notif_time, "setTextColor", textColor)
                            bigViews.setInt(R.id.notif_label, "setTextColor", textColor)
                            bigViews.setChronometer(R.id.notif_time, chronometerBase, null, true)
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                                bigViews.setChronometerCountDown(R.id.notif_time, true)
                            } else {
                                bigViews.setTextViewText(R.id.notif_time, timeStr)
                            }

                            // Collapsed view (28sp Chronometer, fits in 64dp)
                            val collapsedViews = RemoteViews(packageName, R.layout.notification_timer_collapsed)
                            collapsedViews.setTextViewText(R.id.notif_label_c, subtitle)
                            collapsedViews.setInt(R.id.notif_time_c, "setTextColor", textColor)
                            collapsedViews.setInt(R.id.notif_label_c, "setTextColor", textColor)
                            collapsedViews.setChronometer(R.id.notif_time_c, chronometerBase, null, true)
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                                collapsedViews.setChronometerCountDown(R.id.notif_time_c, true)
                            } else {
                                collapsedViews.setTextViewText(R.id.notif_time_c, timeStr)
                            }

                            // Fine recupero senza permesso «Sveglie e promemoria»: allo zero è il sistema a far scadere
                            // il countdown (setTimeoutAfter, allarme esatto suo) e il deleteIntent mostra l'avviso.
                            // Codice 1003: il 1002 è dell'allarme, che viene annullato a parte.
                            val timeoutIntent = PendingIntent.getBroadcast(
                                this, 1003,
                                Intent(this, TimerFinishedReceiver::class.java).apply {
                                    addFlags(Intent.FLAG_RECEIVER_FOREGROUND)
                                    putExtra("title", args["title"] as? String ?: "")
                                    putExtra("endAt", chronometerBase)
                                },
                                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                            )

                            val launchIntent = Intent(this, MainActivity::class.java).apply {
                                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                            }
                            val launchPendingIntent = PendingIntent.getActivity(
                                this, 100, launchIntent,
                                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                            )

                            val notification = NotificationCompat.Builder(this, channelId)
                                .setSmallIcon(R.drawable.ic_notification)
                                .setColor(0xFFFF6B00.toInt())
                                .setOngoing(true)
                                .setSilent(true)
                                .setAutoCancel(false)
                                .setOnlyAlertOnce(true)
                                .setCategory(NotificationCompat.CATEGORY_STOPWATCH)
                                .setCustomContentView(collapsedViews)
                                .setCustomBigContentView(bigViews)
                                .setStyle(NotificationCompat.DecoratedCustomViewStyle())
                                .setContentIntent(launchPendingIntent)
                                .setTimeoutAfter(durationMs.coerceAtLeast(1L))
                                .setDeleteIntent(timeoutIntent)
                                .build()

                            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                            nm.notify(1, notification)
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("TIMER_NOTIF_ERROR", e.message, null)
                        }
                    }
                    "cancelTimerNotification" -> {
                        try {
                            cancelTimerNotifications()
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("CANCEL_ERROR", e.message, null)
                        }
                    }
                    "cancelCountdownNotification" -> {
                        try {
                            cancelCountdownNotification()
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("CANCEL_COUNTDOWN_ERROR", e.message, null)
                        }
                    }
                    "scheduleTimerFinishedNotification" -> {
                        try {
                            @Suppress("UNCHECKED_CAST")
                            val args = call.arguments as Map<String, Any>
                            val delayMs = (args["delayMs"] as? Number)?.toLong() ?: 0L
                            val title = args["title"] as? String ?: ""
                            val body = args["body"] as? String ?: ""
                            scheduleTimerFinishedNotification(delayMs, title, body)
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("SCHEDULE_TIMER_FINISHED_ERROR", e.message, null)
                        }
                    }
                    "cancelTimerFinishedNotification" -> {
                        try {
                            cancelScheduledTimerFinishedNotification()
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("CANCEL_TIMER_FINISHED_ERROR", e.message, null)
                        }
                    }
                    "scheduleStreakReminderNotification" -> {
                        try {
                            @Suppress("UNCHECKED_CAST")
                            val args = call.arguments as Map<String, Any>
                            val delayMs = (args["delayMs"] as? Number)?.toLong() ?: 0L
                            val title = args["title"] as? String ?: ""
                            val body = args["body"] as? String ?: ""
                            scheduleStreakReminderNotification(delayMs, title, body)
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("SCHEDULE_STREAK_REMINDER_ERROR", e.message, null)
                        }
                    }
                    "cancelStreakReminderNotification" -> {
                        try {
                            cancelScheduledStreakReminderNotification()
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("CANCEL_STREAK_REMINDER_ERROR", e.message, null)
                        }
                    }
                    "updateWidget" -> {
                        try {
                            GymWidgetProvider.updateAll(this)
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("WIDGET_UPDATE_ERROR", e.message, null)
                        }
                    }
                    "isMiui" -> {
                        val isMiui = isMiuiDevice()
                        result.success(isMiui)
                    }
                    "isSamsung" -> {
                        result.success(isSamsungDevice())
                    }
                    "openAutoStartSettings" -> {
                        try {
                            openAutoStartSettings()
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("AUTOSTART_ERROR", e.message, null)
                        }
                    }
                    "openBatterySettings" -> {
                        try {
                            openBatterySettings()
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("BATTERY_ERROR", e.message, null)
                        }
                    }
                    "saveImage" -> {
                        // sharecard in Galleria (Pictures/GymApp o Movies/GymApp); Android < 10 senza permesso = false e si ripiega sul foglio di sistema
                        try {
                            val path = call.argument<String>("path")!!
                            val video = path.endsWith(".mp4")
                            val values = android.content.ContentValues().apply {
                                put(android.provider.MediaStore.MediaColumns.DISPLAY_NAME, "GymApp_${System.currentTimeMillis()}.${if (video) "mp4" else "png"}")
                                put(android.provider.MediaStore.MediaColumns.MIME_TYPE, if (video) "video/mp4" else "image/png")
                                if (Build.VERSION.SDK_INT >= 29) put(android.provider.MediaStore.MediaColumns.RELATIVE_PATH, if (video) "Movies/GymApp" else "Pictures/GymApp")
                            }
                            val table = if (video) android.provider.MediaStore.Video.Media.EXTERNAL_CONTENT_URI else android.provider.MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                            val uri = contentResolver.insert(table, values)!!
                            contentResolver.openOutputStream(uri)!!.use { out ->
                                File(path).inputStream().use { it.copyTo(out) }
                            }
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    "videoStart", "videoFrame", "videoEnd" -> videoThread.execute {
                        try {
                            when (call.method) {
                                "videoStart" -> {
                                    cardVideo?.release()
                                    cardVideo = CardVideo(call.argument<String>("path")!!)
                                }
                                "videoFrame" -> cardVideo!!.add(
                                    call.argument<ByteArray>("rgba")!!, call.argument<Int>("w")!!,
                                    call.argument<Int>("h")!!, call.argument<Int>("ticks")!!)
                                else -> {
                                    val v = cardVideo
                                    cardVideo = null
                                    v?.finish()
                                }
                            }
                            runOnUiThread { result.success(null) }
                        } catch (e: Exception) {
                            cardVideo?.release()
                            cardVideo = null
                            runOnUiThread { result.error("VIDEO_ERROR", e.toString(), null) }
                        }
                    }
                    "copyImage" -> {
                        // adesivo trasparente negli appunti: si incolla nella storia
                        try {
                            val uri = androidx.core.content.FileProvider.getUriForFile(
                                this, "$packageName.gymshare", File(call.argument<String>("path")!!))
                            (getSystemService(Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager)
                                .setPrimaryClip(android.content.ClipData.newUri(contentResolver, "GymApp", uri))
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    "shareInstagram" -> {
                        // sharecard dritta in Instagram (Feed, Storie, Direct li sceglie Instagram); false = non installato
                        try {
                            val path = call.argument<String>("path")!!
                            val uri = androidx.core.content.FileProvider.getUriForFile(
                                this, "$packageName.gymshare", File(path))
                            startActivity(Intent(Intent.ACTION_SEND).apply {
                                type = if (path.endsWith(".mp4")) "video/mp4" else "image/png"
                                putExtra(Intent.EXTRA_STREAM, uri)
                                setPackage("com.instagram.android")
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                            })
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        GoogleMobileAdsPlugin.unregisterNativeAdFactory(flutterEngine, "workout_native")
        workoutNativeAdFactory = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun isMiuiDevice(): Boolean {
        return Build.MANUFACTURER.lowercase() == "xiaomi" ||
            !getSystemProperty("ro.miui.ui.version.name").isNullOrEmpty() ||
            !getSystemProperty("ro.miui.ui.version.code").isNullOrEmpty()
    }

    private fun isSamsungDevice(): Boolean {
        return Build.MANUFACTURER.lowercase() == "samsung"
    }

    private fun getSystemProperty(key: String): String? {
        return try {
            val cls = Class.forName("android.os.SystemProperties")
            val method = cls.getMethod("get", String::class.java)
            method.invoke(null, key) as? String
        } catch (e: Exception) {
            null
        }
    }

    private fun openAutoStartSettings() {
        val miuiIntents = listOf(
            // MIUI 12+
            Intent().setComponent(ComponentName(
                "com.miui.securitycenter",
                "com.miui.permcenter.autostart.AutoStartManagementActivity"
            )),
            // HyperOS / MIUI 14
            Intent().setComponent(ComponentName(
                "com.miui.securitycenter",
                "com.miui.powercenter.PowerAndPerformanceActivity"
            )),
            // Alternative MIUI
            Intent().setComponent(ComponentName(
                "com.miui.powerkeeper",
                "com.miui.powerkeeper.ui.HiddenAppsConfigActivity"
            )),
        )
        for (intent in miuiIntents) {
            try {
                startActivity(intent)
                return
            } catch (e: Exception) {
                // Try next
            }
        }
        // Fallback: general app settings
        try {
            val intent = android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS.let {
                Intent(it).apply { data = android.net.Uri.parse("package:$packageName") }
            }
            startActivity(intent)
        } catch (e: Exception) {}
    }

    private fun openBatterySettings() {
        // Try Samsung-specific battery usage settings
        val samsungIntents = listOf(
            Intent().setComponent(ComponentName(
                "com.samsung.android.lool",
                "com.samsung.android.sm.ui.battery.BatteryActivity"
            )),
            Intent().setComponent(ComponentName(
                "com.samsung.android.sm",
                "com.samsung.android.sm.ui.battery.BatteryActivity"
            )),
        )
        for (intent in samsungIntents) {
            try {
                startActivity(intent)
                return
            } catch (e: Exception) {}
        }
        // Fallback: app details settings
        try {
            val intent = Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                data = android.net.Uri.parse("package:$packageName")
            }
            startActivity(intent)
        } catch (e: Exception) {}
    }
}
