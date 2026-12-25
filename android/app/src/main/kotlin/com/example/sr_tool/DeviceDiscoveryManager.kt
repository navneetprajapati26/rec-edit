package com.example.sr_tool

import android.content.Context
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import android.util.DisplayMetrics
import android.view.WindowManager

class DeviceDiscoveryManager(private val context: Context) {
    fun getCameras(): List<CameraDevice> {
        val manager = context.getSystemService(Context.CAMERA_SERVICE) as CameraManager
        return try {
            manager.cameraIdList.map { id ->
                val chars = manager.getCameraCharacteristics(id)
                val facing = chars.get(CameraCharacteristics.LENS_FACING)
                val label = when (facing) {
                    CameraCharacteristics.LENS_FACING_FRONT -> "Front Camera ($id)"
                    CameraCharacteristics.LENS_FACING_BACK -> "Rear Camera ($id)"
                    else -> "Camera $id"
                }
                CameraDevice(id = id, name = label)
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    fun getMicrophones(): List<MicrophoneDevice> {
        val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val list = mutableListOf(MicrophoneDevice(id = "default", name = "Default Microphone"))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val inputs = audio.getDevices(AudioManager.GET_DEVICES_INPUTS)
            for (d in inputs) {
                val typeLabel = when (d.type) {
                    AudioDeviceInfo.TYPE_BUILTIN_MIC -> "Built-in Microphone"
                    AudioDeviceInfo.TYPE_WIRED_HEADSET -> "Wired Headset Mic"
                    AudioDeviceInfo.TYPE_BLUETOOTH_SCO -> "Bluetooth Mic"
                    AudioDeviceInfo.TYPE_USB_DEVICE, AudioDeviceInfo.TYPE_USB_HEADSET -> "USB Microphone"
                    else -> "Audio Input ${d.id}"
                }
                val product = d.productName?.toString()?.takeIf { it.isNotBlank() } ?: typeLabel
                list.add(MicrophoneDevice(id = d.id.toString(), name = product))
            }
        }
        return list
    }

    fun getDisplays(): List<DisplayDevice> {
        val size = getDisplaySize()
        return listOf(DisplayDevice(id = "main-display", name = "Device Screen (${size.first}×${size.second})"))
    }

    fun getDisplaySize(): Pair<Int, Int> {
        val wm = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val bounds = wm.currentWindowMetrics.bounds
            Pair(bounds.width(), bounds.height())
        } else {
            val metrics = DisplayMetrics()
            @Suppress("DEPRECATION")
            wm.defaultDisplay.getRealMetrics(metrics)
            Pair(metrics.widthPixels, metrics.heightPixels)
        }
    }

    fun getDisplayDensityDpi(): Int = context.resources.displayMetrics.densityDpi

    fun refresh(): DeviceInventory = DeviceInventory(
        cameras = getCameras(),
        microphones = getMicrophones(),
        displays = getDisplays(),
        windows = emptyList(),
        screenDiscoveryError = null,
    )
}
