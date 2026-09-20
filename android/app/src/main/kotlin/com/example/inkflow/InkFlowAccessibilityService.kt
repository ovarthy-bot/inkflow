package com.example.inkflow

import android.accessibilityservice.AccessibilityService
import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.provider.Settings
import android.text.TextUtils
import android.util.Log
import android.view.accessibility.AccessibilityEvent

/**
 * S Pen yuvaya takıldığında ekranı kapatmak için kullanılır.
 *
 * NEDEN DevicePolicyManager.lockNow() DEĞİL?
 * lockNow() sistemde STRONG_AUTH_REQUIRED_AFTER_DPM_LOCK_NOW bayrağını kurar;
 * keyguard bundan sonra biyometriği (yüz tanıma / parmak izi) reddedip PIN /
 * desen / şifre ister. Bu, uygulama tarafından kapatılamaz.
 *
 * GLOBAL_ACTION_LOCK_SCREEN ise güç tuşuna basmakla aynı yolu izler
 * (uyut + keyguard'ı kilitle) ve strong-auth istemez; yani yüz tanıma ile
 * kilit açma ekran kapandıktan sonra da çalışmaya devam eder.
 *
 * Bu servis hiçbir olay dinlemez ve ekran içeriğini okumaz
 * (bkz. res/xml/accessibility_service_config.xml); yalnızca kilitleme
 * eylemini tetiklemek için vardır. API 28+ gerektirir.
 */
class InkFlowAccessibilityService : AccessibilityService() {

    companion object {
        private const val TAG = "InkFlowA11y"

        @Volatile
        var instance: InkFlowAccessibilityService? = null

        /** Kullanıcı Ayarlar > Erişilebilirlik'ten servisi açmış mı? */
        fun isEnabled(context: Context): Boolean {
            if (instance != null) return true
            val expected = ComponentName(context, InkFlowAccessibilityService::class.java)
            val enabled = Settings.Secure.getString(
                context.contentResolver,
                Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
            ) ?: return false
            val splitter = TextUtils.SimpleStringSplitter(':')
            splitter.setString(enabled)
            while (splitter.hasNext()) {
                val cn = ComponentName.unflattenFromString(splitter.next())
                if (cn != null && cn == expected) return true
            }
            return false
        }

        /** Ekranı güç tuşu gibi kilitler. Servis kapalıysa false döner. */
        fun lockScreen(): Boolean {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
                Log.w(TAG, "GLOBAL_ACTION_LOCK_SCREEN requires API 28+")
                return false
            }
            val service = instance
            if (service == null) {
                Log.w(TAG, "Accessibility service is not connected — cannot lock screen")
                return false
            }
            return service.performGlobalAction(GLOBAL_ACTION_LOCK_SCREEN)
        }
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
        Log.d(TAG, "Accessibility service connected")
    }

    override fun onUnbind(intent: android.content.Intent?): Boolean {
        if (instance === this) instance = null
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        super.onDestroy()
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        // Kasıtlı olarak boş: hiçbir olay işlenmez.
    }

    override fun onInterrupt() {}
}
