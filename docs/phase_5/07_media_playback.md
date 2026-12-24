# 7. Synchronized editor playback

Editing needs one playhead for all sources. EditComposition.make builds AVMutableComposition tracks from the project's recorded IDs. FrameInstruction gives AVFoundation the active track IDs and the layout. EditorCompositor.startRequest receives decoded frames at one composition time. A private render queue applies each source's preferred transform and calls LayerRenderer. Its result goes into an AVFoundation-owned output buffer.

EditorSession.swift creates one AVPlayerItem. Its videoComposition uses a 720-pixel short side for interactive work. Its audioMix applies mute and volume. AVPlayerItemVideoOutput supplies the edited BGRA image to PreviewTexture. Flutter can therefore draw selection handles over the native pixels. This replaces the Phase 4 platform view for editor playback.

On a layout change the session replaces video instructions. A paused player seeks to its current time with zero tolerance to refresh the image. A timeline edit installs a rebuilt item and clamps its position. The UI polls position independently of the media clock. Preview speed and temporary speaker mute affect only playback.

## Cleanup and debugging

EditorSession lives on MainActor. close invalidates its timer, pauses playback, releases the player item and unregisters the texture. The timer closure captures the session weakly. For a blank preview check item.error, output.hasNewPixelBuffer and source track IDs. RunnerTests verifies both initial delivery and another frame after a paused color change.
