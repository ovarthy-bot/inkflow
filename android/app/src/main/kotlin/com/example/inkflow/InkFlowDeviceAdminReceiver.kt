package com.example.inkflow

import android.app.admin.DeviceAdminReceiver

/**
 * Device-admin component used only for S Pen dock screen-off.
 * Android does not allow ordinary applications to force the display off;
 * DevicePolicyManager.lockNow() is the supported API for this use case.
 */
class InkFlowDeviceAdminReceiver : DeviceAdminReceiver()
