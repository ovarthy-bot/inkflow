package com.example.inkflow

import android.Manifest
import android.app.KeyguardManager
import android.app.NotificationManager
import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.util.Log
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val CHANNEL = "inkflow/spen_events"
    private val TAG = "MainActivity"
    private var methodChannel: MethodChannel? = null
    private var pendingSPenLaunch = false

    companion object {
        private const val REQUEST_NOTIFICATION_PERMISSION = 1001
        private const val REQUEST_DEVICE_ADMIN = 1002
        var isAppForeground = false

        fun isDeviceAdminActive(context: Context): Boolean {
            val dpm = context.getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager
            val admin = ComponentName(context, InkFlowDeviceAdminReceiver::class.java)
            return dpm.isAdminActive(admin)
        }

        fun lockDevice(context: Context): Boolean {
            return try {
                val dpm = context.getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager
                val admin = ComponentName(context, InkFlowDeviceAdminReceiver::class.java)
                if (!dpm.isAdminActive(admin)) {
                    false
                } else {
                    dpm.lockNow()
                    true
                }
            } catch (e: Exception) {
                Log.e("MainActivity", "Device lock failed: ${e.message}")
                false
            }
        }
    }

    override fun onStart() {
        super.onStart()
        isAppForeground = true
    }

    override fun onStop() {
        super.onStop()
        isAppForeground = false
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // ÖNEMLİ: Kilit ekranı flag'lerini super.onCreate()'den ÖNCE ayarla!
        // FlutterActivity.super.onCreate() pencereyi oluşturur, bu yüzden
        // flag'ler önceden set edilmezse activity kilit ekranının arkasında kalır.
        if (intent?.getBooleanExtra("isSPenLaunch", false) == true) {
            Log.d(TAG, "onCreate: S Pen launch detected — setting lock screen flags BEFORE super")

            // Modern API (27+)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                setShowWhenLocked(true)
                setTurnScreenOn(true)
            }

            // Pencere flag'leri — hem eski hem yeni Android için
            window.addFlags(
                @Suppress("DEPRECATION")
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON or
                WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON or
                WindowManager.LayoutParams.FLAG_DISMISS_KEYGUARD
            )
        }

        super.onCreate(savedInstanceState)

        // Kilit ekranını programatik olarak kaldır
        if (intent?.getBooleanExtra("isSPenLaunch", false) == true) {
            dismissKeyguard()
            // SPenReceiver'ın gönderdiği bildirimi kaldır
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.cancel(SPenReceiver.NOTIFICATION_ID)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)

        methodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialSPenIntent" -> {
                    val wasSPenLaunch = pendingSPenLaunch
                    pendingSPenLaunch = false
                    Log.d(TAG, "getInitialSPenIntent queried → $wasSPenLaunch")
                    result.success(wasSPenLaunch)
                }
                "checkOverlayPermission" -> {
                    result.success(Settings.canDrawOverlays(this))
                }
                "requestOverlayPermission" -> {
                    val intent = Intent(
                        Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                        Uri.parse("package:$packageName")
                    )
                    startActivity(intent)
                    result.success(null)
                }
                // Bildirim izni kontrolü ve isteği (Android 13+)
                "checkNotificationPermission" -> {
                    result.success(hasNotificationPermission())
                }
                "requestNotificationPermission" -> {
                    requestNotificationPermission()
                    result.success(null)
                }
                // Full-screen intent izni kontrolü ve isteği (Android 14+)
                "checkFullScreenIntentPermission" -> {
                    result.success(hasFullScreenIntentPermission())
                }
                "requestFullScreenIntentPermission" -> {
                    requestFullScreenIntentPermission()
                    result.success(null)
                }
                "checkDeviceAdmin" -> {
                    result.success(isDeviceAdminActive(this))
                }
                "requestDeviceAdmin" -> {
                    requestDeviceAdmin()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        readSPenIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)

        if (intent.getBooleanExtra("isSPenDocked", false)) {
            Log.d(TAG, "onNewIntent: SPen docked received, closing app.")
            intent.removeExtra("isSPenDocked")
            
            // Tell Flutter to handle dock event
            methodChannel?.invokeMethod("onSPenDocked", null)
            
            val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val isMemoActive = prefs.getBoolean("flutter_isMemoScreenActive", false)
            
            if (isMemoActive) {
                // Remove every flag that could keep the display awake. Then use
                // the supported device-admin lock API so the display actually
                // goes to sleep instead of merely showing the keyguard.
                window.clearFlags(
                    WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON or
                            WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON or
                            WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                            WindowManager.LayoutParams.FLAG_DISMISS_KEYGUARD
                )
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                    setTurnScreenOn(false)
                    setShowWhenLocked(false)
                }
                if (!lockDevice(this)) {
                    Log.w(TAG, "Device-admin lock unavailable; finishing Activity only")
                }
                finishAndRemoveTask()
            }
            return
        }

        if (intent.getBooleanExtra("isSPenLaunch", false)) {
            Log.d(TAG, "onNewIntent: SPen launch received")

            val powerManager = getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
            val isScreenOn = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.KITKAT_WATCH) {
                powerManager.isInteractive
            } else {
                @Suppress("DEPRECATION")
                powerManager.isScreenOn
            }

            if (isAppForeground && isScreenOn) {
                Log.d(TAG, "App is already active and screen is on, ignoring S-Pen remove")
                intent.removeExtra("isSPenLaunch")
                return
            }


            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                setShowWhenLocked(true)
                setTurnScreenOn(true)
            }
            window.addFlags(
                @Suppress("DEPRECATION")
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON or
                WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON or
                WindowManager.LayoutParams.FLAG_DISMISS_KEYGUARD
            )
            dismissKeyguard()

            // Bildirimi kaldır
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.cancel(SPenReceiver.NOTIFICATION_ID)

            intent.removeExtra("isSPenLaunch")
            methodChannel?.invokeMethod("onSPenDetached", null)
        }
    }

    /**
     * KeyguardManager ile kilit ekranını kaldır.
     * Bu, PIN/desen kilidi olan cihazlarda kullanıcıya kilit açma ekranı gösterir,
     * kilitsiz cihazlarda direkt geçer.
     */
    private fun dismissKeyguard() {
        try {
            val keyguardManager = getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                keyguardManager.requestDismissKeyguard(this, object : KeyguardManager.KeyguardDismissCallback() {
                    override fun onDismissSucceeded() {
                        Log.d(TAG, "Keyguard dismissed successfully")
                    }
                    override fun onDismissCancelled() {
                        Log.d(TAG, "Keyguard dismiss cancelled by user")
                    }
                    override fun onDismissError() {
                        Log.e(TAG, "Keyguard dismiss error")
                    }
                })
            }
        } catch (e: Exception) {
            Log.e(TAG, "dismissKeyguard failed: ${e.message}")
        }
    }

    private fun requestDeviceAdmin() {
        try {
            val admin = ComponentName(this, InkFlowDeviceAdminReceiver::class.java)
            val intent = Intent(android.app.admin.DevicePolicyManager.ACTION_ADD_DEVICE_ADMIN).apply {
                putExtra(DevicePolicyManager.EXTRA_DEVICE_ADMIN, admin)
                putExtra(
                    DevicePolicyManager.EXTRA_ADD_EXPLANATION,
                    "S Pen yuvaya takıldığında InkFlow'un ekranı güvenli şekilde kapatabilmesi için gereklidir."
                )
            }
            startActivityForResult(intent, REQUEST_DEVICE_ADMIN)
        } catch (e: Exception) {
            Log.e(TAG, "Could not request device admin: ${e.message}")
        }
    }

    private fun hasNotificationPermission(): Boolean {
        return if (Build.VERSION.SDK_INT >= 33) {
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) ==
                    PackageManager.PERMISSION_GRANTED
        } else {
            true // Android 12 ve altında izin gerekmiyor
        }
    }

    private fun requestNotificationPermission() {
        if (Build.VERSION.SDK_INT >= 33) {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                REQUEST_NOTIFICATION_PERMISSION
            )
        }
    }

    private fun hasFullScreenIntentPermission(): Boolean {
        return if (Build.VERSION.SDK_INT >= 34) {
            val nm = getSystemService(NotificationManager::class.java)
            nm.canUseFullScreenIntent()
        } else {
            true // Android 13 ve altında izin gerekmiyor
        }
    }

    private fun requestFullScreenIntentPermission() {
        if (Build.VERSION.SDK_INT >= 34) {
            try {
                val intent = Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT).apply {
                    data = Uri.parse("package:$packageName")
                }
                startActivity(intent)
            } catch (e: Exception) {
                Log.e(TAG, "Could not open full-screen intent settings: ${e.message}")
            }
        }
    }

    private fun readSPenIntent(intent: Intent?) {
        if (intent?.getBooleanExtra("isSPenLaunch", false) == true) {
            Log.d(TAG, "readSPenIntent: pendingSPenLaunch = true")
            pendingSPenLaunch = true
            intent.removeExtra("isSPenLaunch")
        }
    }
}
