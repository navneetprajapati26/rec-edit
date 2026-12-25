# 08 — Web Video Composition

- **Studio Live Preview**: Reuses live `<video>` elements inside a CSS container query (`container-type: inline-size`) matching exact percentage coordinates from the shared Dart layout JSON (`x`, `y`, `width`, `height`, `fill`/`fit`, `shape`, `radius`, `border`, `padding`, `opacity`, `mirror`, `gradient`).
- **Editor Preview & Export**: Shared `renderComposition(ctx, width, height, layout, sourcesMap, bgImg)` draws background colors, linear gradients, background images, crop rectangles, rounded/circular clip masks, mirror transforms, and borders onto an HTML Canvas.
- Because both preview and export consume the exact same layout coordinates, resizing the browser window never changes recorded or exported framing.
