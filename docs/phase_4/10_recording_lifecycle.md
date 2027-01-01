# 10. Keeping the recorder consistent

Media/Recording/RecordingManager.swift owns the native state. lib/features/studio/presentation/controllers/session_state.dart maps the generated names into the existing studio model. The setup controller holds device IDs while the studio is mounted.

```mermaid
stateDiagram-v2
  idle --> preparing: start preview
  preparing --> previewing: first composite
  preparing --> idle: cancel
  previewing --> recording: start writer
  previewing --> idle: stop preview
  recording --> finalizing: stop or interruption
  finalizing --> playback: validated MOV
  playback --> idle: new video
  preparing --> failed: device error
  previewing --> failed: source lost
  finalizing --> failed: invalid movie
  failed --> idle: reset
```

@MainActor serializes state changes. Swift can run another operation during await, so begin also checks the changing flag. defer clears that flag when the command exits. Flutter disables competing actions while awaiting the reply. The renderer owns the writer until the stop barrier. A pending failure during writer startup is handled once the writer exists.

release drops the current synchronizer identity so late callbacks from old sessions are ignored. It drains the render queue, unregisters the texture, stops AVFoundation and ScreenCaptureKit and ends the process activity after writing. MainFlutterWindow.close and AppDelegate.applicationShouldTerminate attempt shutdown before closing. Force quit or power loss can interrupt finalization.

## Debug

Compare native status with the session label. If setup fails, refresh devices and verify access in the actual app build. If a device disappears during recording, the manager tries to finalize the available data. Inspect playback or the error message before retrying. Test repeated starts, minimized recording and quit during recording separately.
