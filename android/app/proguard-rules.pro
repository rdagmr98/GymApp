# flutter_local_notifications salva le notifiche programmate con Gson: R8 toglie la firma generica
# di TypeToken e ogni cancel()/zonedSchedule va in "Missing type parameter" (promemoria streak mai
# programmato, crash del ScheduledNotificationBootReceiver). Flutter include questo file da sé.
-keepattributes Signature
-keep class com.google.gson.reflect.TypeToken { *; }
-keep class * extends com.google.gson.reflect.TypeToken
-keep class com.dexterous.** { *; }
