# 5. Fixed Core Image layout

Media/Composition/VideoLayout.swift stores the canvas, the two rectangles, the radius and Rec.709 navy color. The supplied dimensions are in points of the 1920 × 1080 output image. Core Image uses a bottom-left origin. coreImageRect subtracts the original maximum Y from 1080. For the camera, 1080 − 810 − 262 gives 8.

placement divides box width and height by input width and height. Fit takes the smaller ratio, so the whole screen remains readable. Fill takes the larger ratio and crops around the center. A 1600 × 900 desktop fits as 1632 × 918, leaving navy above and below. The mask follows the fitted desktop. The webcam always occupies its 262 × 262 box.

## Rendering

In VideoCompositor.swift, layer wraps each buffer in a CIImage, positions it with CGAffineTransform and crops it. CIRoundedRectangleGenerator creates a white mask over black. CIBlendWithMask applies the desktop and then the camera. The compositor caches one mask per role and replaces it when the geometry changes. Swift lazy var defers constructing the background until first use.

The private render queue reuses a CIContext and renders directly into BGRA IOSurface buffers with a Rec.709 destination color space. A nine-buffer allocation threshold bounds the pool. The output is shared with the texture and encoder. A busy pool skips a frame.

## Debug

Run RunnerTests.layout and encodeAndReadBack. The latter checks navy, desktop and webcam pixels. For a misplaced camera, inspect the Y conversion first. For softened text compare the screen capture size, actual fitted width and scaling. The numeric design is the reference for this phase.
