# 7. Showing native frames in Flutter

A 1080p BGRA image is about 8 MB. Sending thirty such images per second through a message codec would add unnecessary copying. Media/Preview/PreviewTexture.swift implements FlutterTexture. Its initializer registers the object with the FlutterTextureRegistry obtained from the plugin registrar.

FrameSynchronizer publishes a completed CVPixelBuffer. A short lock replaces the latest strong reference. A pending flag coalesces notifications while the platform thread is busy. DispatchQueue.main.async calls textureFrameAvailable using the registered ID. The Flutter engine calls copyPixelBuffer on its rendering path. Unmanaged.passRetained transfers a retained reference to the engine. Swift ARC keeps the current buffer alive until another replaces it.

The studio receives the ID through Pigeon. studio_screen.dart displays Texture inside a 16:9 AspectRatio. The encoder reads the same output independently of whether the window is minimized.

## Cleanup and diagnosis

RecordingManager.release cancels the render timer before unregistering the texture on the main actor. A weak reference in the pending notification closure allows the provider to go away. A negative ID means it was unregistered.

If a preview is blank, check registration, first complete output and the texture ID in that order. Stop and restart preview several times. Watch the memory graph for old PreviewTexture instances or references to pooled buffers. Bounds on retained images matter even when Flutter stops painting.
