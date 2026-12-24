# 8. Cutting an edited timeline

Timeline in edit_model.dart stores ordered half-open source intervals in integer milliseconds. A range includes its start and excludes its end. The player position is measured on the shortened timeline. These two coordinates differ after the first removal.

For a ten-second recording, delete edited seconds 2 through 4. The remaining intervals are [0, 2000) and [4000, 10000). Edited second 2 now maps to source second 4. Removing edited seconds 1 through 4 next leaves [0, 1000) and [6000, 10000). The removal crosses an existing seam.

slice intersects the requested edited range with each retained interval, translating intersections back to source positions. remove joins slices before and after the selection. split preserves adjacent ranges for independent selection. sourceAt maps a seam to the next retained interval. editedAt returns null for removed source time. Keep at least one frame. The frame grid uses the nominal frame rate. Variable-frame-rate imports may have uneven sample spacing.

## Working in the timeline

Scrub with the pointer. Drag the amber handles or press I and O. Choose Keep selected range to trim, or Delete to remove the selection. Command+B splits and selects the right clip. Clear the selection before marking a new range. Double-click a segment to select it. Drag the horizontal divider to resize the timeline. Zoom keeps the playhead in view and loads thumbnails near the visible area. Use Zoom to frames for a 24-pixel frame grid and Fit timeline to return. Click the timeline so the arrow keys step through frames. With a canvas layer selected, the arrows move that layer instead.

To keep one frame, pause on it, press I, step forward once, press O and choose Keep selected range. The out point is exclusive. Undo restores the full clip.

EditComposition.make converts millisecond bounds near a frame boundary to CMTime with timescale 60000. It intersects each interval with each source track's available time and inserts the material at the shared edited cursor plus any initial delay. Inspect the inserted time ranges if sync changes across a seam. Duration arithmetic uses integer ranges and CMTime. Native decoding and output still obey frame and sample boundaries.
