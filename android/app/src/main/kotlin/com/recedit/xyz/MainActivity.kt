package com.recedit.xyz

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private lateinit var permissionManager: PermissionManager
    private var recordingManager: RecordingManager? = null
    private var projectBridge: ProjectBridge? = null
    private var webcam: PhoneWebcam? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        permissionManager = PermissionManager(this)
        val discovery = DeviceDiscoveryManager(this)
        val storage = ProjectStorageService(this)
        val flutterApi = RecorderFlutterApi(messenger)
        val recorder = RecordingManager(
            context = this,
            textures = flutterEngine.renderer,
            permissions = permissionManager,
            discovery = discovery,
            storage = storage,
            flutterApi = flutterApi,
        )
        recordingManager = recorder
        val analysis = AudioAnalysisService()
        val exporter = VideoExportService(storage)
        val projBridge = ProjectBridge(flutterEngine.renderer, storage, analysis, exporter)
        projectBridge = projBridge

        RecorderHostApi.setUp(
            messenger,
            RecorderBridge(this, permissionManager, discovery, recorder, flutterApi),
        )
        ProjectApi.setUp(messenger, projBridge)
        val phoneWebcam = PhoneWebcam(this, flutterEngine.renderer, WebcamEvents(messenger))
        webcam = phoneWebcam
        WebcamApi.setUp(messenger, phoneWebcam)

        // Lightweight read-only channel exposing actual upright texture dimensions
        // so Flutter never stretches portrait/landscape Android textures into the wrong box.
        MethodChannel(messenger, "recedit/view_meta").setMethodCallHandler { call, result ->
            when (call.method) {
                "size" -> {
                    val kind = call.argument<String>("kind") ?: "editor"
                    if (kind == "studio") {
                        val size = recorder.previewDisplaySize()
                        result.success(mapOf("width" to size.first, "height" to size.second))
                    } else {
                        result.success(
                            mapOf(
                                "width" to projBridge.player.videoWidth,
                                "height" to projBridge.player.videoHeight,
                            )
                        )
                    }
                }
                "layers" -> {
                    val kind = call.argument<String>("kind") ?: "editor"
                    if (kind == "studio") {
                        val camSize = recorder.previewDisplaySize()
                        result.success(
                            mapOf(
                                "screenTextureId" to null,
                                "cameraTextureId" to recorder.status().textureId,
                                "screenWidth" to 1280,
                                "screenHeight" to 720,
                                "cameraWidth" to camSize.first,
                                "cameraHeight" to camSize.second,
                            )
                        )
                    } else {
                        result.success(
                            mapOf(
                                "screenTextureId" to projBridge.player.screenTextureId(),
                                "cameraTextureId" to projBridge.player.cameraTextureId(),
                                "screenWidth" to projBridge.player.screenWidth,
                                "screenHeight" to projBridge.player.screenHeight,
                                "cameraWidth" to projBridge.player.cameraWidth,
                                "cameraHeight" to projBridge.player.cameraHeight,
                            )
                        )
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == 1003) {
            permissionManager.handleProjectionResult(resultCode, data)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        when (requestCode) {
            1001 -> permissionManager.handleRuntimePermissionResult(PermissionKind.CAMERA, grantResults)
            1002 -> permissionManager.handleRuntimePermissionResult(PermissionKind.MICROPHONE, grantResults)
            PhoneWebcam.PERMISSION_REQUEST -> webcam?.onPermissionResult()
        }
    }

    override fun onStart() {
        super.onStart()
        webcam?.onVisible(true)
    }

    override fun onStop() {
        webcam?.onVisible(false)
        super.onStop()
    }

    override fun onDestroy() {
        webcam?.dispose()
        projectBridge?.dispose()
        recordingManager?.dispose()
        super.onDestroy()
    }
}
