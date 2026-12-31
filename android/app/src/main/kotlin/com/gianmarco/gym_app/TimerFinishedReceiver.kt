package com.gianmarco.gym_app

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.SystemClock
import androidx.core.app.NotificationCompat

class TimerFinishedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        // Arriva da due strade: scadenza del countdown (deleteIntent) e allarme di riserva. Vince la prima.
        val now = SystemClock.elapsedRealtime()
        val endAt = intent.getLongExtra("endAt", now)
        if (now < endAt - 1500) return // countdown tolto a mano prima della fine: resta l'allarme
        PendingIntent.getBroadcast(
            context, 1002, Intent(context, TimerFinishedReceiver::class.java),
            PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE
        )?.let { (context.getSystemService(Context.ALARM_SERVICE) as AlarmManager).cancel(it) }

        // Il countdown nella notifica persistente (Chronometer nativo) non si ferma da solo allo
        // zero: su MIUI il Timer Dart che dovrebbe cancellarlo può essere ritardato in background,
        // e il countdown scorre in negativo. Questo receiver è schedulato via AlarmManager sullo
        // stesso istante di scadenza e sopravvive alla sospensione, quindi cancella qui la notifica
        // di countdown indipendentemente da Dart.
        clearCountdownNotification(context)
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                "timer_gym_alert",
                "Timer Fine Recupero",
                NotificationManager.IMPORTANCE_HIGH
            )
            nm.createNotificationChannel(channel)
        }

        val title = intent.getStringExtra("title").orEmpty().ifBlank { "TORNA AD ALLENARTI!" }
        val body = intent.getStringExtra("body").orEmpty()

        val launchIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val launchPendingIntent = PendingIntent.getActivity(
            context, 100, launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val notification = NotificationCompat.Builder(context, "timer_gym_alert")
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title)
            // solo «TORNA AD ALLENARTI!» (utente 2026-12-08): il corpo compare solo se passato
            .apply { if (body.isNotBlank()) setContentText(body).setStyle(NotificationCompat.BigTextStyle().bigText(body)) }
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setAutoCancel(true)
            .setOnlyAlertOnce(true) // se arrivano tutte e due le strade suona una volta
            // da quanto è finito il recupero (utente 2026-12-31)
            .setWhen(System.currentTimeMillis() - (now - endAt))
            .setShowWhen(true)
            .setUsesChronometer(true)
            .setDefaults(NotificationCompat.DEFAULT_ALL)
            .setContentIntent(launchPendingIntent)
            .build()

        nm.notify(0, notification)
    }
}
