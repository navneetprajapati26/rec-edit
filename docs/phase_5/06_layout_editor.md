# 6. Layers and presets

Read layout_controls.dart, edit_model.dart, Media/Editing/Project.swift and Media/Composition/LayerRenderer.swift together. CanvasLayout uses design pixels at the stored width and height. The original YouTube preset uses 1920 × 1080 with a navy 0D1721 background. Screen and camera have separate LayerStyle values.

LayerCanvas scales pointer deltas by the ratio between preview width and design width. It draws only selection controls. Drag a layer or one of its four corners. Arrow keys move a selected layer in design pixels. The aspect lock constrains changes. Canvas center and boundary snapping assists placement. Numeric fields commit when submitted or focus leaves. Inspector controls edit visibility, fit, fill, padding, matte, border, radius and webcam mirror and shape.

LayerRenderer.draw converts top-left coordinates to Core Image's origin. placement computes a uniform scale. Cropping happens in the rendered result. The outer rounded mask, inset border, matte and content are composed over solid color, gradient or an imported background. CIContext is reused and mask entries are bounded. The same renderer supplies recording preview, timeline frames, playback and export.

## Presets

WorkspaceState.presets combines five built-ins with custom layout snapshots. Save preset copies only the layout. Rename, duplicate, delete and set defaults from Layout Presets. Existing projects keep independent snapshots. Images are referenced by the UUID of the application-managed copy.

## Debug

Check that integer JSON values and floating-point drag values represent the same design units. Switch from 16:9 to portrait and back. Compare the recording preview and export at the same timestamp. If the background image is missing, remove it or select another copy.

## Studio live view

Open New Recording to arrange placeholder layers even before granting capture access. Once camera, microphone and a display or window are selected, preview starts automatically. Recording still requires the Record button. Use Media setup to stop the live view and change devices. Resume live view restarts the same selection.

StudioScreen coalesces rapid changes while one updatePreviewLayout call is in flight. RecorderBridge forwards the layout to RecordingManager. FrameSynchronizer applies it on the render queue and reuses the compositor unless the output size changes. Recording starts with a snapshot from that queue. The inspector is hidden during recording. ProjectBridge holds a weak reference to the actual Flutter window for minimizing and exits full screen first if needed.
