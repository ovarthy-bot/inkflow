package com.example.inkflow

import android.Manifest
import android.app.KeyguardManager
import android.app.NotificationManager
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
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
    private val CLIPBOARD_CHANNEL = "inkflow/clipboard"
    private val MYSCRIPT_MATH_CHANNEL = "inkflow/myscript_math"
    private val TAG = "MainActivity"
    private var methodChannel: MethodChannel? = null
    private var clipboardChannel: MethodChannel? = null
    private var myScriptMathChannel: MethodChannel? = null
    private var pendingSPenLaunch = false
    private val myScriptMathEngine by lazy { MyScriptMathEngine(applicationContext) }

    companion object {
        private const val REQUEST_NOTIFICATION_PERMISSION = 1001
        var isAppForeground = false
        @Volatile
        var instance: MainActivity? = null

        /**
         * Ekranı kapatır. Güç tuşuyla aynı yolu izleyen erişilebilirlik
         * eylemi (GLOBAL_ACTION_LOCK_SCREEN) kullanılır; DevicePolicyManager
         * .lockNow() KULLANILMAZ çünkü lockNow() strong-auth gerektirir ve
         * yüz tanıma / parmak izi ile kilit açmayı devre dışı bırakır.
         */
        fun lockDevice(): Boolean {
            return try {
                InkFlowAccessibilityService.lockScreen()
            } catch (e: Exception) {
                Log.e("MainActivity", "Screen lock failed: ${e.message}")
                false
            }
        }

        /**
         * Kilitleme, show-when-locked / keep-screen-on penceresi hâlâ bağlıyken
         * yapılırsa Samsung'da panel açık kalabiliyor. Bu yüzden önce flag'ler
         * temizlenir, activity kapatılır, kilitleme pencere gittikten sonra
         * yapılır.
         */
        fun scheduleScreenOff(context: Context) {
            val appContext = context.applicationContext
            val handler = Handler(Looper.getMainLooper())
            // İlk deneme: activity penceresi kalktıktan sonra.
            handler.postDelayed({
                val locked = lockDevice()
                Log.d("MainActivity", "Delayed screen-off lock result=$locked")
            }, 400)
            // Samsung bazen task tamamen gidene kadar paneli açık tutar;
            // ekran hâlâ etkileşimliyse ikinci bir deneme yap.
            handler.postDelayed({
                val pm = appContext.getSystemService(Context.POWER_SERVICE) as PowerManager
                if (pm.isInteractive) {
                    val locked = lockDevice()
                    Log.d("MainActivity", "Screen still on — retry lock result=$locked")
                }
            }, 900)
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
        instance = this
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
                "checkAccessibilityService" -> {
                    result.success(InkFlowAccessibilityService.isEnabled(this))
                }
                "requestAccessibilityService" -> {
                    openAccessibilitySettings()
                    result.success(null)
                }
                "lockDeviceAndExit" -> {
                    clearWakeAndLockscreenFlags()
                    scheduleScreenOff(this@MainActivity)
                    finishAndRemoveTask()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        // Pano: Flutter'ın Clipboard API'si yalnızca düz metin yazar; renk ve
        // biçimi korumak için metni HTML ile birlikte ClipData'ya koyuyoruz.
        clipboardChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CLIPBOARD_CHANNEL)
        clipboardChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "setRichText" -> {
                    val text = call.argument<String>("text") ?: ""
                    val html = call.argument<String>("html")
                    try {
                        val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                        val clip = if (html.isNullOrEmpty()) {
                            ClipData.newPlainText("InkFlow", text)
                        } else {
                            ClipData.newHtmlText("InkFlow", text, html)
                        }
                        clipboard.setPrimaryClip(clip)
                        result.success(null)
                    } catch (e: Exception) {
                        Log.e(TAG, "setRichText failed: ${e.message}")
                        result.error("clipboard_failed", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        // El yazısından matematik tanıma (bkz. MyScriptMathEngine.kt).
        // Tanıma işlemi (native MyScript motoru) bloklayıcı olduğu için ana
        // thread'de ÇALIŞTIRILMAZ -- ayrı bir thread'de çalışır, sonuç
        // Handler ile ana thread'e geri gönderilir (MethodChannel.Result
        // yalnızca platform/ana thread'den çağrılabilir).
        myScriptMathChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MYSCRIPT_MATH_CHANNEL)
        myScriptMathChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "recognize" -> {
                    @Suppress("UNCHECKED_CAST")
                    val strokes = call.argument<List<List<Map<String, Any>>>>("strokes") ?: emptyList()
                    val scale = (call.argument<Number>("scaleUnitsPerMm") ?: 10.0).toFloat()
                    val mainHandler = Handler(Looper.getMainLooper())
                    Thread {
                        try {
                            val latex = myScriptMathEngine.recognize(strokes, scale)
                            mainHandler.post { result.success(latex) }
                        } catch (e: Throwable) {
                            // UnsatisfiedLinkError gibi native yükleme hataları Exception
                            // değil Error'dır; yakalanmazsa uygulama çöker.
                            Log.e(TAG, "MyScript recognize failed: ${e.message}", e)
                            mainHandler.post { result.error("myscript_failed", e.message, null) }
                        }
                    }.start()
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
            Log.d(TAG, "onNewIntent: SPen docked received, delegating to Flutter.")
            intent.removeExtra("isSPenDocked")
            
            // Tell Flutter to handle dock event. Flutter will call lockDeviceAndExit when ready.
            methodChannel?.invokeMethod("onSPenDocked", null)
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

    override fun onDestroy() {
        if (instance === this) {
            instance = null
        }
        super.onDestroy()
    }

    fun notifySPenDocked() {
        methodChannel?.invokeMethod("onSPenDocked", null)
    }

    fun clearWakeAndLockscreenFlags() {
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

    private fun openAccessibilitySettings() {
        try {
            startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
        } catch (e: Exception) {
            Log.e(TAG, "Could not open accessibility settings: ${e.message}")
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
