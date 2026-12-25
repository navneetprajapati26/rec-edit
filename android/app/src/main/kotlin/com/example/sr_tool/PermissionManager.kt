package com.example.sr_tool

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.projection.MediaProjectionManager
import android.os.Build
import androidx.core.content.ContextCompat

class PermissionManager(private val activity: Activity) {
    private var projectionIntent: Intent? = null
    private var projectionResultCode: Int = Activity.RESULT_CANCELED

    var onProjectionResult: ((Boolean) -> Unit)? = null
    var onRuntimePermissionResult: ((PermissionKind, PermissionStatus) -> Unit)? = null

    fun hasProjectionConsent(): Boolean =
        projectionResultCode == Activity.RESULT_OK && projectionIntent != null

    fun consumeProjectionData(): Pair<Int, Intent>? {
        if (!hasProjectionConsent()) return null
        val pair = Pair(projectionResultCode, projectionIntent!!)
        // Single-use token on Android 14+; clear after handing to foreground service.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            projectionIntent = null
            projectionResultCode = Activity.RESULT_CANCELED
        }
        return pair
    }

    fun checkPermissions(): RecorderPermissions = RecorderPermissions(
        camera = check(PermissionKind.CAMERA),
        microphone = check(PermissionKind.MICROPHONE),
        screenRecording = check(PermissionKind.SCREEN_RECORDING),
    )

    fun check(kind: PermissionKind): PermissionStatus = when (kind) {
        PermissionKind.CAMERA -> {
            val granted = ContextCompat.checkSelfPermission(
                activity, Manifest.permission.CAMERA
            ) == PackageManager.PERMISSION_GRANTED
            if (granted) PermissionStatus.GRANTED else PermissionStatus.NOT_DETERMINED
        }
        PermissionKind.MICROPHONE -> {
            val granted = ContextCompat.checkSelfPermission(
                activity, Manifest.permission.RECORD_AUDIO
            ) == PackageManager.PERMISSION_GRANTED
            if (granted) PermissionStatus.GRANTED else PermissionStatus.NOT_DETERMINED
        }
        PermissionKind.SCREEN_RECORDING -> {
            if (hasProjectionConsent()) PermissionStatus.GRANTED else PermissionStatus.NOT_GRANTED
        }
    }

    fun requestPermission(kind: PermissionKind, requestCode: Int) {
        when (kind) {
            PermissionKind.CAMERA -> {
                val perms = mutableListOf(Manifest.permission.CAMERA)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                    ContextCompat.checkSelfPermission(activity, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
                ) {
                    perms.add(Manifest.permission.POST_NOTIFICATIONS)
                }
                activity.requestPermissions(perms.toTypedArray(), requestCode)
            }
            PermissionKind.MICROPHONE -> {
                activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), requestCode)
            }
            PermissionKind.SCREEN_RECORDING -> {
                val mgr = activity.getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
                @Suppress("DEPRECATION")
                activity.startActivityForResult(mgr.createScreenCaptureIntent(), requestCode)
            }
        }
    }

    fun handleProjectionResult(resultCode: Int, data: Intent?) {
        if (resultCode == Activity.RESULT_OK && data != null) {
            projectionResultCode = resultCode
            projectionIntent = data
            onProjectionResult?.invoke(true)
        } else {
            projectionResultCode = Activity.RESULT_CANCELED
            projectionIntent = null
            onProjectionResult?.invoke(false)
        }
    }

    fun handleRuntimePermissionResult(kind: PermissionKind, grantResults: IntArray) {
        val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        onRuntimePermissionResult?.invoke(
            kind,
            if (granted) PermissionStatus.GRANTED else PermissionStatus.DENIED,
        )
    }
}
