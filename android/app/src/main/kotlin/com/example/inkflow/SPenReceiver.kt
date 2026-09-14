package com.example.inkflow

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.graphics.PixelFormat
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.util.Log
import android.view.View
import android.view.WindowManager

/**
 * S Pen çıkarıldığında InkFlow'un memo sayfasını açar.
 *
 * HİBRİT YAKLAŞIM — üç farklı yöntem birlikte denenir:
 *
 * 1. WakeLock ile ekranı uyandır
 * 2. Doğrudan startActivity() dene (uygulama öndeyken çalışır)
 * 3. Full-screen intent notification gönder (ekran kapalı + uygulama kapalıyken çalışır)
 * 4. Overlay trampoline dene (ek güvence, SYSTEM_ALERT_WINDOW izni varsa)
 *
 * Hangi yöntem başarılı olursa activity başlar, diğerleri sessizce başarısız olur.
 */
class SPenReceiver : BroadcastReceiver() {
    private val TAG = "SPenReceiver"

    companion object {
        const val CHANNEL_ID = "spen_memo_channel"
        const val NOTIFICATION_ID = 7891
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != "com.samsung.pen.INSERT") return

        val penInsert = intent.getBooleanExtra("penInsert", true)
        Log.d(TAG, "SPEN_BROADCAST_RECEIVED penInsert=$penInsert")

        if (penInsert) {
            // Ekranı SADECE memo (Quick Memo) ekranı o an aktifken otomatik
            // kapat. Diğer tüm durumlarda (uygulama kapalı, ana ekran, not
            // listesi, ayarlar, vb.) bu olayı yok say — S Pen'in yuvaya
            // takılması kendi başına uygulamayı kapatmamalı/kilitlememeli.
            val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val memoScreenActive = prefs.getBoolean("flutter.isMemoScreenActive", false)

            if (!memoScreenActive || !MainActivity.isAppForeground) {
                Log.d(TAG, "SPEN_INSERT_EVENT ignored — memo screen not active (memoScreenActive=$memoScreenActive, appForeground=${MainActivity.isAppForeground})")
                return
            }

            Log.d(TAG, "SPEN_INSERT_EVENT (pen docked while memo screen active) — locking and turning screen off")

            // DevicePolicyManager.lockNow() is the supported Android API that
            // locks the device and puts the display to sleep. Not: bu çağrı,
            // Android'in cihaz-yönetici (device admin) ile yapılan programatik
            // kilitlemelerde güvenlik gereği bir sonraki açılışta birincil
            // kimlik doğrulamayı (PIN/desen/şifre) zorunlu kılması nedeniyle
            // yüz tanıma/parmak izi gibi biyometrik yöntemleri bir kerelik
            // devre dışı bırakabilir. Bu, işletim sisteminin lockNow() için
            // tasarladığı davranıştır ve uygulama tarafında atlatılamaz; bu
            // yüzden bu çağrı artık yalnızca kullanıcının bilerek memo
            // ekranını kullandığı anda tetikleniyor.
            if (MainActivity.lockDevice(context)) {
                Log.d(TAG, "Device locked successfully; display should turn off")
                return
            }

            // Fallback until the one-time device-admin permission is enabled.
            val closeIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra("isSPenDocked", true)
            }
            try {
                context.startActivity(closeIntent)
            } catch (e: Exception) {
                Log.e(TAG, "Failed to send close intent: ${e.message}")
            }
            return
        }

        // Ayar kontrolü
        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val autoLaunch = prefs.getBoolean("flutter.autoLaunchOnSPenRemove", true)
        if (!autoLaunch) {
            Log.d(TAG, "InkFlow launch skipped (setting is off)")
            return
        }

        if (MainActivity.isAppForeground) {
            Log.d(TAG, "App is already active, ignoring S-Pen remove in receiver")
            return
        }

        Log.d(TAG, "SPEN_REMOVED — attempting to launch InkFlow memo")

        val pendingResult = goAsync()

        val launchIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra("isSPenLaunch", true)
        }

        // 1. CPU ve ekranı uyandır
        val powerManager = context.getSystemService(Context.POWER_SERVICE) as PowerManager
        var wakeLock: PowerManager.WakeLock? = null
        try {
            @Suppress("DEPRECATION")
            wakeLock = powerManager.newWakeLock(
                PowerManager.SCREEN_BRIGHT_WAKE_LOCK or
                        PowerManager.ACQUIRE_CAUSES_WAKEUP or
                        PowerManager.ON_AFTER_RELEASE,
                "inkflow:spen_wakelock"
            )
            wakeLock.acquire(10_000)
            Log.d(TAG, "WakeLock acquired — screen should wake up")
        } catch (e: Exception) {
            Log.e(TAG, "WakeLock failed: ${e.message}")
        }

        // 2. Doğrudan startActivity dene (uygulama öndeyken/BAL muafiyeti varken çalışır)
        try {
            context.startActivity(launchIntent)
            Log.d(TAG, "Direct startActivity succeeded")
        } catch (e: Exception) {
            Log.d(TAG, "Direct startActivity failed (expected from background): ${e.message}")
        }

        // 3. Full-screen intent notification gönder (ekran kapalıyken/arka planda asıl çözüm)
        try {
            sendFullScreenNotification(context, launchIntent)
        } catch (e: Exception) {
            Log.e(TAG, "Full-screen notification failed: ${e.message}")
        }

        // 4. Overlay trampoline dene (ek güvence, SYSTEM_ALERT_WINDOW izni varsa)
        if (Settings.canDrawOverlays(context)) {
            try {
                launchViaOverlayTrampoline(context, launchIntent)
            } catch (e: Exception) {
                Log.e(TAG, "Overlay trampoline failed: ${e.message}")
            }
        }

        // 5. PendingIntent fallback (Android 14+ BAL modu ile)
        try {
            launchViaPendingIntent(context, launchIntent)
        } catch (e: Exception) {
            Log.e(TAG, "PendingIntent fallback failed: ${e.message}")
        }

        // Temizlik
        Handler(Looper.getMainLooper()).postDelayed({
            try {
                val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                nm.cancel(NOTIFICATION_ID)
            } catch (_: Exception) {}

            if (wakeLock?.isHeld == true) {
                try { wakeLock.release() } catch (_: Exception) {}
            }
            pendingResult.finish()
        }, 3000)
    }

    private fun sendFullScreenNotification(context: Context, launchIntent: Intent) {
        // Notification channel oluştur
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "S Pen Memo",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "S Pen çıkarıldığında memo ekranını açar"
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                setBypassDnd(true)
            }
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.createNotificationChannel(channel)
        }

        val pendingIntentFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }

        val fullScreenPI = PendingIntent.getActivity(
            context, 0, launchIntent, pendingIntentFlags
        )

        val notification = Notification.Builder(context, CHANNEL_ID).apply {
            setSmallIcon(R.drawable.ic_notification)
            setContentTitle("InkFlow")
            setContentText("S Pen Memo")
            setCategory(Notification.CATEGORY_ALARM)
            setFullScreenIntent(fullScreenPI, true)
            setAutoCancel(true)
            setTimeoutAfter(5000)
        }.build()

        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.notify(NOTIFICATION_ID, notification)
        Log.d(TAG, "Full-screen notification sent")
    }

    private fun launchViaOverlayTrampoline(context: Context, launchIntent: Intent) {
        val windowManager = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
        val overlayView = View(context)

        val params = WindowManager.LayoutParams(
            1, 1,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                    WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                    WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT
        )

        var attached = false
        try {
            windowManager.addView(overlayView, params)
            attached = true
            Log.d(TAG, "Overlay attached — process now has a visible window")

            context.startActivity(launchIntent)
            Log.d(TAG, "MEMO_ACTIVITY_STARTED (via overlay trampoline)")
        } catch (e: Exception) {
            Log.e(TAG, "Overlay trampoline startActivity failed: ${e.message}")
        } finally {
            Handler(Looper.getMainLooper()).postDelayed({
                if (attached) {
                    try {
                        windowManager.removeView(overlayView)
                    } catch (_: Exception) {}
                }
            }, 500)
        }
    }

    private fun launchViaPendingIntent(context: Context, launchIntent: Intent) {
        val pendingIntentFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val pendingIntent = PendingIntent.getActivity(context, 1, launchIntent, pendingIntentFlags)

        try {
            if (Build.VERSION.SDK_INT >= 34) {
                val options = android.app.ActivityOptions.makeBasic()
                options.setPendingIntentBackgroundActivityStartMode(
                    android.app.ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED
                )
                pendingIntent.send(context, 0, null, null, null, null, options.toBundle())
                Log.d(TAG, "PendingIntent sent with BAL mode allowed (API 34+)")
            } else {
                pendingIntent.send()
                Log.d(TAG, "PendingIntent sent (legacy)")
            }
        } catch (e: Exception) {
            Log.d(TAG, "PendingIntent failed: ${e.message}")
        }
    }
}
