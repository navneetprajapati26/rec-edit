# 2. Camera capture

The dropdown supplies an AVFoundation uniqueID. A camera name can change or match another camera. Media/Capture/CameraCaptureManager.swift resolves the ID again at start to catch unplugging since discovery.

RecordingManager.start calls start on a detached task. AVCaptureDeviceInput connects the device to the shared AVCaptureSession. The session prefers hd1280x720 when supported. CameraCaptureManager checks activeFormat.videoSupportedFrameRateRanges before setting both frame durations to 1/30 second. A device with different capabilities keeps its supported cadence. RotationCoordinator provides the capture angle at setup. The video output applies it when supported.

Swift guard ... else exits early for missing devices. defer schedules unlockForConfiguration at the end of the block even if a later statement throws. The lock only covers format changes. startRunning and stopRunning are synchronous calls, so the manager keeps them off the UI actor.

## Follow a frame

AVCaptureVideoDataOutput calls captureOutput on the devices queue. Swift's === checks object identity so the same delegate can distinguish the microphone output. The camera path extracts the imageBuffer, converts the timestamp and calls FrameSynchronizer.video. The synchronizer holds up to four camera buffers. alwaysDiscardsLateVideoFrames limits backlog upstream.

## Switching and diagnosis

Stop preview, reopen Media setup, choose the new camera and restart preview. stop removes observers and delegates before stopping the session. A disconnection posts a notification that the render queue consumes. If the camera FPS counter stays at zero, inspect authorization, device ID, active format and the session running state. If the camera appears rotated, verify the angle and connection support at startup.
