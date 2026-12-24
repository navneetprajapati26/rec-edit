# 3. Display and window capture

Media/Capture/ScreenCaptureManager.swift resolves the current SCShareableContent when starting. DeviceDiscoveryManager.displayID uses the same UUID or numeric fallback as the setup list. Reopening a window may change its window ID.

Swift switch config.kind chooses a filter. The display branch excludes the running application by process ID to keep the preview out of the recording. The window branch uses desktopIndependentWindow. The stream shows the cursor and disables system audio. It scales contentRect by pointPixelScale up to a 3840 × 2160 envelope, keeping the source aspect ratio. These are capture dimensions. The final canvas is 1920 × 1080.

## Delivery and ownership

SCStream invokes its output delegate on a dedicated queue. The guard in didOutputSampleBuffer unwraps the attachments and accepts complete frames. An idle frame leaves the latest valid image in FrameSynchronizer. Three saved screen images and a stream queueDepth of five limit retention of native surfaces.

The manager owns its stream and a cancellable monitor. Every three seconds the monitor checks the selected ID, including minimized windows in the lookup. A weak capture of frames avoids extending its lifetime. stop cancels the monitor, stops the stream and removes the output.

## Debug

A static desktop can legitimately produce very few updates. Watch the composited and camera rates while moving the mouse. If access fails, launch the app directly and check Privacy & Security. For a closed window, expect an interruption and an attempt to finish any active recording. Verify resizing and switching Spaces with the intended application.
