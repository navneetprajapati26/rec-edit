import AVFoundation
import CoreGraphics
import CoreImage
import CoreText

struct SourceLayer {
  let role: String
  let id: CMPersistentTrackID
  let transform: CGAffineTransform
}

struct VisualSegmentSpec {
  let range: CMTimeRange
  let trackID: CMPersistentTrackID
  let transform: CGAffineTransform
  let fitMode: String
}

/// Describes a single visual layer (real decoded video or AI placeholder card)
/// rendered inside a multi-asset `FrameInstruction` segment.
struct MultiAssetLayerSpec {
  let clipId: String
  let track: String
  let zIndex: Int
  let fitMode: String
  var layerOverride: LayerStyle?
  let sourceTrackID: CMPersistentTrackID?
  let transform: CGAffineTransform
  let placeholder: Bool
  let label: String
  let durationMs: Int64
  var imageURL: URL? = nil
}

extension MultiAssetLayerSpec {
  static func trackPriority(_ track: String) -> Int {
    switch track {
    case "main", "screen": return 0
    case "camera": return 1
    case "overlay": return 2
    default: return 3
    }
  }
}

struct MultiAssetSegmentSpec {
  let range: CMTimeRange
  let layers: [MultiAssetLayerSpec]
}

struct AudioSliceSpec {
  let range: CMTimeRange
  let volume: Float
}

struct AudioTrackSpec {
  let track: AVCompositionTrack
  let slices: [AudioSliceSpec]
}

/// Bounded LRU cache of `AVURLAsset` instances so multiple clips referencing the
/// same media file share one asset without unbounded memory growth.
actor EditAssetCache {
  static let shared = EditAssetCache()
  private let limit = 24
  private var entries: [String: (modified: Date?, size: Int64?, asset: AVURLAsset)] = [:]
  private var order: [String] = []

  func asset(for url: URL) -> AVURLAsset {
    let resolved = url.resolvingSymlinksInPath()
    let values = try? resolved.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
    let modified = values?.contentModificationDate
    let size = values?.fileSize.map(Int64.init)
    let key = resolved.path
    if let existing = entries[key], existing.modified == modified, existing.size == size {
      if let idx = order.firstIndex(of: key) {
        order.remove(at: idx)
        order.append(key)
      }
      return existing.asset
    }
    let fresh = AVURLAsset(url: resolved)
    entries[key] = (modified, size, fresh)
    order.removeAll { $0 == key }
    order.append(key)
    while order.count > limit {
      let evicted = order.removeFirst()
      entries.removeValue(forKey: evicted)
    }
    return fresh
  }

  func clear() {
    entries.removeAll()
    order.removeAll()
  }
}

/// Shared Core Image renderer for multi-asset timelines, gaps, and AI placeholder cards.
/// Used by `EditorCompositor` and directly by `EditorSession` / `FrameSampler` / `MovieExport`
/// for empty or placeholder-only timelines (which have zero underlying video tracks).
final class MultiAssetFrameRenderer {
  let context = CIContext(options: [.cacheIntermediates: false])
  private var background: (id: String, image: CIImage)?
  private var staticImages: [URL: CIImage] = [:]
  private var staticImageOrder: [URL] = []

  private func loadStaticImage(at url: URL) -> CIImage? {
    if let cached = staticImages[url] { return cached }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: 4096,
    ]
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
      return nil
    }
    let ci = CIImage(cgImage: cgImage)
    if staticImageOrder.count >= 16, let oldest = staticImageOrder.first {
      staticImageOrder.removeFirst()
      staticImages.removeValue(forKey: oldest)
    }
    staticImages[url] = ci
    staticImageOrder.append(url)
    return ci
  }
  private var masks: [String: CIImage] = [:]
  private var placeholderCards: [String: CIImage] = [:]

  private func color(_ hex: String) -> CIColor {
    let clean = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
    let rgb = UInt32(clean, radix: 16) ?? 0
    return CIColor(
      red: CGFloat((rgb >> 16) & 255) / 255,
      green: CGFloat((rgb >> 8) & 255) / 255,
      blue: CGFloat(rgb & 255) / 255,
      alpha: 1,
      colorSpace: VideoLayout.space
    )!
  }

  private func mask(_ rect: CGRect, _ radius: CGFloat, _ canvas: CGRect) throws -> CIImage {
    let key = "\(rect)-\(radius)-\(canvas)"
    if let cached = masks[key] { return cached }
    guard let rounded = CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
      "inputExtent": CIVector(cgRect: rect),
      "inputRadius": radius,
      "inputColor": CIColor.white,
    ])?.outputImage else {
      throw MediaFailure("Unable to create rounded mask.")
    }
    let result = rounded.composited(over: CIImage(color: .black)).cropped(to: canvas)
    if masks.count >= 24 { masks.removeAll() }
    masks[key] = result
    return result
  }

  private func backgroundImage(_ layout: CanvasLayout, canvas: CGRect) throws -> CIImage {
    var image = CIImage(color: color(layout.color)).cropped(to: canvas)
    if let gradient = layout.gradient,
       let ramp = CIFilter(name: "CILinearGradient", parameters: [
         "inputPoint0": CIVector(x: 0, y: canvas.height),
         "inputPoint1": CIVector(x: canvas.width, y: 0),
         "inputColor0": color(layout.color),
         "inputColor1": color(gradient),
       ])?.outputImage {
      image = ramp.cropped(to: canvas)
    }
    if let id = layout.imageID {
      if background?.id != id {
        let options: [CFString: Any] = [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
          kCGImageSourceThumbnailMaxPixelSize: 4096,
        ]
        guard UUID(uuidString: id) != nil,
              let source = CGImageSourceCreateWithURL(BackgroundAsset.url(id) as CFURL, nil),
              let photo = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
          throw MediaFailure("Background image missing. Select a new image or clear the background.")
        }
        background = (id, CIImage(cgImage: photo))
      }
      if let photo = background?.image {
        let rect = VideoLayout().placement(photo.extent.size, in: canvas, fill: true)
        let factor = rect.width / photo.extent.width
        image = photo.transformed(
          by: CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: factor, y: factor)
        ).cropped(to: canvas).composited(over: image)
      }
    } else {
      background = nil
    }
    return image
  }

  private func defaultLayerStyle(for track: String, fitMode: String, layout: CanvasLayout) -> LayerStyle {
    let fill = fitMode == "fill"
    switch track {
    case "main":
      return LayerStyle(x: 0, y: 0, width: layout.width, height: layout.height, radius: 0, fill: fill, visible: true)
    case "camera":
      var style = layout.camera
      style.fill = fill
      style.visible = true
      return style
    case "screen":
      var style = layout.screen
      style.fill = fill
      style.visible = true
      return style
    default: // "overlay"
      if layout.screen.visible {
        var style = layout.screen
        style.fill = fill
        style.visible = true
        return style
      }
      return LayerStyle(x: 0, y: 0, width: layout.width, height: layout.height, radius: 0, fill: fill, visible: true)
    }
  }

  private func formatDuration(_ ms: Int64) -> String {
    let totalSeconds = max(0, Double(ms) / 1000.0)
    if totalSeconds < 60 {
      return String(format: "%.1fs", totalSeconds)
    }
    let minutes = Int(totalSeconds) / 60
    let seconds = Int(totalSeconds) % 60
    return String(format: "%d:%02d", minutes, seconds)
  }

  private func placeholderCard(label: String, durationMs: Int64, size: CGSize) -> CIImage {
    let width = max(64, Int(size.width.rounded()))
    let height = max(64, Int(size.height.rounded()))
    let safeLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
    let displayLabel = safeLabel.isEmpty ? "AI Visual Slot" : (safeLabel.count > 44 ? String(safeLabel.prefix(41)) + "..." : safeLabel)
    let badgeText = "AI Clip Slot · \(formatDuration(durationMs))"
    let key = "\(width)x\(height)|\(displayLabel)|\(badgeText)"
    if let cached = placeholderCards[key] { return cached }

    let colorSpace = VideoLayout.space
    guard let ctx = CGContext(
      data: nil,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: width * 4,
      space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    ) else {
      return CIImage(color: CIColor(red: 0.08, green: 0.12, blue: 0.17, alpha: 1)).cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
    }

    let rect = CGRect(x: 0, y: 0, width: width, height: height)
    let inset = max(6.0, Double(min(width, height)) * 0.04)
    let cardRect = rect.insetBy(dx: inset, dy: inset)
    let cardRadius = min(28, min(cardRect.width, cardRect.height) * 0.10)

    // Background slate fill
    ctx.setFillColor(red: 0.09, green: 0.13, blue: 0.19, alpha: 1.0)
    ctx.fill(rect)

    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cardRadius, cornerHeight: cardRadius, transform: nil)
    ctx.setFillColor(red: 0.11, green: 0.16, blue: 0.23, alpha: 1.0)
    ctx.addPath(cardPath)
    ctx.fillPath()

    // Subtle dashed border indicator
    let lineWidth = max(2.0, Double(min(width, height)) * 0.008)
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.setStrokeColor(red: 0.36, green: 0.54, blue: 0.72, alpha: 0.85)
    ctx.setLineWidth(lineWidth)
    ctx.setLineDash(phase: 0, lengths: [lineWidth * 4, lineWidth * 2.6])
    ctx.strokePath()
    ctx.restoreGState()

    let baseFontSize = max(12, min(cardRect.width * 0.045, cardRect.height * 0.11))
    let badgeFontSize = max(10, baseFontSize * 0.62)

    func drawCenteredText(_ text: String, fontSize: CGFloat, weight: CTFontSymbolicTraits, color: CGColor, centerY: CGFloat, maxWidth: CGFloat) {
      let font = CTFontCreateWithName("HelveticaNeue" as CFString, fontSize, nil)
      let finalFont = CTFontCreateCopyWithSymbolicTraits(font, fontSize, nil, weight, weight) ?? font
      let attrs: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): finalFont,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
      ]
      let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
      let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
      let drawX = cardRect.midX - min(bounds.width, maxWidth) / 2
      let drawY = centerY - bounds.height / 2 - bounds.origin.y
      ctx.saveGState()
      ctx.clip(to: cardRect.insetBy(dx: 16, dy: 8))
      ctx.textPosition = CGPoint(x: drawX, y: drawY)
      CTLineDraw(line, ctx)
      ctx.restoreGState()
    }

    // Pill badge
    let badgeFont = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, badgeFontSize, nil)
    let badgeAttrs: [NSAttributedString.Key: Any] = [
      NSAttributedString.Key(kCTFontAttributeName as String): badgeFont,
      NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0.72, green: 0.87, blue: 1.0, alpha: 1.0),
    ]
    let badgeLine = CTLineCreateWithAttributedString(NSAttributedString(string: badgeText, attributes: badgeAttrs))
    let badgeBounds = CTLineGetBoundsWithOptions(badgeLine, .useOpticalBounds)
    let padX = badgeFontSize * 0.9
    let padY = badgeFontSize * 0.45
    let pillWidth = min(cardRect.width - 32, badgeBounds.width + padX * 2)
    let pillHeight = badgeBounds.height + padY * 2
    let pillCenterY = cardRect.midY - baseFontSize * 0.75
    let pillRect = CGRect(
      x: cardRect.midX - pillWidth / 2,
      y: pillCenterY - pillHeight / 2,
      width: pillWidth,
      height: pillHeight
    )
    let pillPath = CGPath(roundedRect: pillRect, cornerWidth: pillHeight / 2, cornerHeight: pillHeight / 2, transform: nil)
    ctx.setFillColor(red: 0.16, green: 0.29, blue: 0.43, alpha: 0.95)
    ctx.addPath(pillPath)
    ctx.fillPath()

    ctx.saveGState()
    ctx.textPosition = CGPoint(
      x: pillRect.midX - badgeBounds.width / 2,
      y: pillRect.midY - badgeBounds.height / 2 - badgeBounds.origin.y
    )
    CTLineDraw(badgeLine, ctx)
    ctx.restoreGState()

    // Label line above badge
    drawCenteredText(
      displayLabel,
      fontSize: baseFontSize,
      weight: .traitBold,
      color: CGColor(red: 0.92, green: 0.95, blue: 0.98, alpha: 1.0),
      centerY: cardRect.midY + baseFontSize * 0.55,
      maxWidth: cardRect.width - 48
    )

    guard let cgImage = ctx.makeImage() else {
      return CIImage(color: CIColor(red: 0.08, green: 0.12, blue: 0.17, alpha: 1)).cropped(to: rect)
    }
    let result = CIImage(cgImage: cgImage)
    if placeholderCards.count >= 24 { placeholderCards.removeAll() }
    placeholderCards[key] = result
    return result
  }

  private func place(
    _ image: CIImage,
    style: LayerStyle,
    layout: CanvasLayout,
    over base: CIImage,
    canvas: CGRect
  ) throws -> CIImage {
    guard style.visible else { return base }
    var image = image
    if let c = style.crop {
      let r = image.extent
      image = image.cropped(to: CGRect(
        x: r.minX + c[0] * r.width,
        y: r.minY + c[3] * r.height,
        width: r.width * (1 - c[0] - c[2]),
        height: r.height * (1 - c[1] - c[3])
      ))
    }
    guard image.extent.width > 0, image.extent.height > 0 else { return base }
    let scale = canvas.width / layout.width
    var box = CGRect(
      x: style.x * scale,
      y: canvas.height - (style.y + style.height) * scale,
      width: style.width * scale,
      height: style.height * scale
    )
    if style.shape == "circle" {
      let side = min(box.width, box.height)
      box = CGRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side, height: side)
    }
    let half = min(box.width, box.height) / 2
    let radius = style.shape == "circle" ? half : (style.shape == "rectangle" ? 0 : min(half, style.radius * scale))
    let stroke = min(max(0, half - 1), style.border * scale)
    let inner = box.insetBy(dx: stroke, dy: stroke)
    let pad = min(max(0, half - stroke - 0.5), style.padding * scale)
    let content = inner.insetBy(dx: pad, dy: pad)
    let target = VideoLayout().placement(image.extent.size, in: content, fill: style.fill)
    let zoom = target.width / image.extent.width
    let transform = CGAffineTransform(translationX: style.mirror ? target.maxX : target.minX, y: target.minY)
      .scaledBy(x: style.mirror ? -zoom : zoom, y: zoom)
      .translatedBy(x: -image.extent.minX, y: -image.extent.minY)
    let source = image.transformed(by: transform).cropped(to: content)
    let matte = CIImage(color: color(style.matte)).cropped(to: inner)
    var layer = source.composited(over: matte)
    if stroke > 0 {
      layer = layer.applyingFilter("CIBlendWithMask", parameters: [
        kCIInputBackgroundImageKey: CIImage(color: color(style.borderColor)).cropped(to: box),
        kCIInputMaskImageKey: try mask(inner, max(0, radius - stroke), canvas),
      ])
    }
    let bounds = !style.fill && stroke == 0 && pad == 0 && style.matte == layout.color && layout.gradient == nil
      ? target : box
    let strength = style.opacity ?? 1
    let alpha = try mask(bounds, radius, canvas).applyingFilter("CIColorMatrix", parameters: [
      "inputRVector": CIVector(x: strength, y: 0, z: 0, w: 0),
      "inputGVector": CIVector(x: 0, y: strength, z: 0, w: 0),
      "inputBVector": CIVector(x: 0, y: 0, z: strength, w: 0),
    ])
    return layer.applyingFilter("CIBlendWithMask", parameters: [
      kCIInputBackgroundImageKey: base,
      kCIInputMaskImageKey: alpha,
    ]).cropped(to: canvas)
  }

  func draw(
    _ layout: CanvasLayout,
    layers: [(spec: MultiAssetLayerSpec, image: CIImage?)],
    into buffer: CVPixelBuffer
  ) throws {
    let canvas = CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
    var image = try backgroundImage(layout, canvas: canvas)
    for entry in layers {
      let spec = entry.spec
      let style = spec.layerOverride ?? defaultLayerStyle(for: spec.track, fitMode: spec.fitMode, layout: layout)
      if !style.visible { continue }
      let scale = canvas.width / layout.width
      let targetSize = CGSize(width: max(64, style.width * scale), height: max(64, style.height * scale))
      let sourceImage: CIImage?
      if spec.placeholder {
        sourceImage = placeholderCard(label: spec.label, durationMs: spec.durationMs, size: targetSize)
      } else if let imageURL = spec.imageURL {
        sourceImage = loadStaticImage(at: imageURL)
      } else {
        sourceImage = entry.image
      }
      if let sourceImage {
        image = try place(sourceImage, style: style, layout: layout, over: image, canvas: canvas)
      }
    }
    context.render(image, to: buffer, bounds: canvas, colorSpace: VideoLayout.space)
    CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, VideoLayout.space, .shouldPropagate)
  }

  func makePixelBuffer(size: CGSize) throws -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    let attrs: [CFString: Any] = [
      kCVPixelBufferCGImageCompatibilityKey: true,
      kCVPixelBufferCGBitmapContextCompatibilityKey: true,
      kCVPixelBufferIOSurfacePropertiesKey: [:] as NSDictionary,
    ]
    let status = CVPixelBufferCreate(
      nil,
      max(2, Int(size.width.rounded())),
      max(2, Int(size.height.rounded())),
      kCVPixelFormatType_32BGRA,
      attrs as CFDictionary,
      &buffer
    )
    guard status == kCVReturnSuccess, let buffer else {
      throw MediaFailure("Unable to allocate canvas frame buffer.")
    }
    return buffer
  }

  func renderCGImage(
    _ layout: CanvasLayout,
    layers: [MultiAssetLayerSpec],
    size: CGSize
  ) throws -> CGImage {
    let buffer = try makePixelBuffer(size: size)
    try draw(layout, layers: layers.map { ($0, nil) }, into: buffer)
    let ci = CIImage(cvPixelBuffer: buffer)
    guard let cg = context.createCGImage(ci, from: ci.extent, format: .BGRA8, colorSpace: VideoLayout.space) else {
      throw MediaFailure("Unable to render frame image.")
    }
    return cg
  }
}

final class FrameInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
  let timeRange: CMTimeRange
  let enablePostProcessing = false
  let containsTweening = false
  let passthroughTrackID = kCMPersistentTrackID_Invalid
  let requiredSourceTrackIDs: [NSValue]?
  let sources: [SourceLayer]
  let layout: CanvasLayout
  let activeVisualTrackID: CMPersistentTrackID?
  let visualFitMode: String?
  let cameraOnlyNoVisual: Bool
  let isCameraOnly: Bool
  let multiLayers: [MultiAssetLayerSpec]?

  init(
    _ sources: [SourceLayer],
    _ layout: CanvasLayout,
    _ timeRange: CMTimeRange,
    activeVisualTrackID: CMPersistentTrackID? = nil,
    visualFitMode: String? = nil,
    cameraOnlyNoVisual: Bool = false,
    isCameraOnly: Bool = false,
    multiLayers: [MultiAssetLayerSpec]? = nil
  ) {
    self.sources = sources
    self.layout = layout
    self.timeRange = timeRange
    self.activeVisualTrackID = activeVisualTrackID
    self.visualFitMode = visualFitMode
    self.cameraOnlyNoVisual = cameraOnlyNoVisual
    self.isCameraOnly = isCameraOnly
    self.multiLayers = multiLayers
    if let multiLayers {
      let ids = Array(Set(multiLayers.compactMap(\.sourceTrackID)))
      requiredSourceTrackIDs = ids.map { NSNumber(value: $0) }
    } else {
      requiredSourceTrackIDs = sources.map { NSNumber(value: $0.id) }
    }
  }

  convenience init(_ sources: [SourceLayer], _ layout: CanvasLayout, _ duration: CMTime) {
    self.init(sources, layout, CMTimeRange(start: .zero, duration: duration))
  }
}

final class EditorCompositor: NSObject, AVVideoCompositing {
  private let queue = DispatchQueue(label: "RECedit.edit.render", qos: .userInitiated)
  private let renderer = LayerRenderer()
  private let multiRenderer = MultiAssetFrameRenderer()
  var sourcePixelBufferAttributes: [String: any Sendable]? {
    [kCVPixelBufferPixelFormatTypeKey as String: [
      kCVPixelFormatType_32BGRA,
      kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
      kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
    ]]
  }
  var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
    [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferMetalCompatibilityKey as String: true,
    ]
  }
  func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

  func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
    queue.async {
      autoreleasepool {
        guard let spec = request.videoCompositionInstruction as? FrameInstruction,
              let target = request.renderContext.newPixelBuffer() else {
          request.finish(with: MediaFailure("Unable to allocate an editor frame."))
          return
        }
        if let multiLayers = spec.multiLayers {
          do {
            let entries: [(spec: MultiAssetLayerSpec, image: CIImage?)] = multiLayers.map { layer in
              guard !layer.placeholder,
                    let trackID = layer.sourceTrackID,
                    let buffer = request.sourceFrame(byTrackID: trackID) else {
                return (layer, nil)
              }
              return (layer, CIImage(cvPixelBuffer: buffer).transformed(by: layer.transform))
            }
            try self.multiRenderer.draw(spec.layout, layers: entries, into: target)
            request.finish(withComposedVideoFrame: target)
          } catch {
            request.finish(with: error)
          }
          return
        }

        func image(role: String) -> CIImage? {
          guard let source = spec.sources.first(where: { $0.role == role }),
                let buffer = request.sourceFrame(byTrackID: source.id) else { return nil }
          return CIImage(cvPixelBuffer: buffer).transformed(by: source.transform)
        }
        var visualImage: CIImage?
        if let visualID = spec.activeVisualTrackID,
           let buffer = request.sourceFrame(byTrackID: visualID) {
          let transform = spec.sources.first(where: { $0.id == visualID })?.transform ?? .identity
          visualImage = CIImage(cvPixelBuffer: buffer).transformed(by: transform)
        }
        let baseScreen = image(role: "screen")
        let cameraImage = image(role: "camera")
        var effectiveLayout = spec.layout
        let screenToDraw: CIImage?
        let cameraToDraw: CIImage?
        let fullFrameCamera = effectiveLayout.camera.visible
          && effectiveLayout.camera.width >= effectiveLayout.width * 0.90
          && effectiveLayout.camera.height >= effectiveLayout.height * 0.90
        if let visualImage {
          screenToDraw = visualImage
          let fill = spec.visualFitMode == "fill"
          if spec.isCameraOnly && fullFrameCamera {
            effectiveLayout.screen = LayerStyle(
              x: 0, y: 0,
              width: effectiveLayout.width,
              height: effectiveLayout.height,
              radius: 0,
              fill: fill,
              visible: true
            )
            cameraToDraw = nil
          } else {
            effectiveLayout.screen.visible = true
            effectiveLayout.screen.fill = fill
            cameraToDraw = cameraImage
          }
        } else if (spec.cameraOnlyNoVisual || (spec.isCameraOnly && spec.activeVisualTrackID != nil)),
                  let cameraImage {
          screenToDraw = nil
          cameraToDraw = cameraImage
          if fullFrameCamera {
            var fullCamera = LayerStyle(
              x: 0, y: 0,
              width: effectiveLayout.width,
              height: effectiveLayout.height,
              radius: 0,
              fill: true,
              mirror: effectiveLayout.camera.mirror,
              visible: true
            )
            fullCamera.crop = effectiveLayout.camera.crop
            effectiveLayout.camera = fullCamera
          }
        } else {
          screenToDraw = baseScreen
          cameraToDraw = cameraImage
        }
        do {
          try self.renderer.draw(effectiveLayout, screen: screenToDraw, camera: cameraToDraw, into: target)
          request.finish(withComposedVideoFrame: target)
        } catch {
          request.finish(with: error)
        }
      }
    }
  }
}

struct EditComposition {
  let asset: AVMutableComposition
  let sources: [SourceLayer]
  let audio: AVCompositionTrack?
  let extraAudio: [(track: AVCompositionTrack, volume: Float)]
  let audioTracks: [AudioTrackSpec]
  let duration: CMTime
  let visualSegments: [VisualSegmentSpec]
  let multiSegments: [MultiAssetSegmentSpec]
  let isCameraOnly: Bool
  let isMultiAsset: Bool
  let isEmpty: Bool

  var hasNoVideoTracks: Bool {
    isEmpty || (isMultiAsset && sources.isEmpty)
  }

  func activeMultiLayers(at time: CMTime) -> [MultiAssetLayerSpec] {
    for segment in multiSegments {
      if time >= segment.range.start && time < segment.range.end {
        return segment.layers
      }
    }
    if time == duration, let last = multiSegments.last, last.range.end == duration {
      return last.layers
    }
    return []
  }

  /// Returns a lightweight copy of this composition with updated per-clip `layerOverride`
  /// and `fitMode` values so interactive resize/drag updates avoid rebuilding AVPlayerItem.
  func withUpdatedClipStyles(_ clips: [TimelineClip]) -> EditComposition {
    let byId = Dictionary(uniqueKeysWithValues: clips.map { ($0.id.lowercased(), $0) })
    let updatedSegments = multiSegments.map { segment -> MultiAssetSegmentSpec in
      let updatedLayers = segment.layers.map { layer -> MultiAssetLayerSpec in
        guard let clip = byId[layer.clipId.lowercased()] else { return layer }
        return MultiAssetLayerSpec(
          clipId: layer.clipId,
          track: layer.track,
          zIndex: layer.zIndex,
          fitMode: clip.fitMode,
          layerOverride: clip.layerOverride,
          sourceTrackID: layer.sourceTrackID,
          transform: layer.transform,
          placeholder: layer.placeholder,
          label: layer.label,
          durationMs: layer.durationMs,
          imageURL: layer.imageURL
        )
      }
      return MultiAssetSegmentSpec(range: segment.range, layers: updatedLayers)
    }
    return EditComposition(
      asset: asset,
      sources: sources,
      audio: audio,
      extraAudio: extraAudio,
      audioTracks: audioTracks,
      duration: duration,
      visualSegments: visualSegments,
      multiSegments: updatedSegments,
      isCameraOnly: isCameraOnly,
      isMultiAsset: isMultiAsset,
      isEmpty: isEmpty
    )
  }

  static func usesMultiAssetTimeline(_ project: MovieProject) -> Bool {
    if project.isEmptyV2Project || project.media.isEmpty || project.isEmptiedTimeline { return true }
    if project.assets.contains(where: { asset in
      if asset.kind == "image" { return true }
      guard let path = asset.relativeMediaPath else { return true } // ai_placeholder
      return path != project.media && !path.hasPrefix("Media/Visuals/")
    }) {
      return true
    }
    if project.clips.contains(where: { $0.placeholder || $0.layerOverride != nil }) {
      return true
    }
    if !project.clips.isEmpty && project.edit.ranges.isEmpty {
      return true
    }
    return false
  }

  static func make(
    _ project: MovieProject,
    _ url: URL,
    projectFolder: URL? = nil,
    preferClips: Bool = false
  ) async throws -> Self {
    let folder = projectFolder ?? (project.media.isEmpty
      ? url
      : url.deletingLastPathComponent().deletingLastPathComponent())
    if preferClips || usesMultiAssetTimeline(project) {
      return try await makeMultiAsset(project, folder: folder)
    }
    return try await makeLegacy(project, url, folder: folder)
  }

  private static func validateAssetURL(relative: String, in folder: URL) throws -> URL {
    guard SchemaV2.isValidRelativeMediaPath(relative) else {
      throw MediaFailure("Invalid media asset path: \(relative).")
    }
    let mediaRoot = folder.appendingPathComponent("Media").resolvingSymlinksInPath().path
    let targetURL = folder.appendingPathComponent(relative)
    let values = try targetURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
    guard values.isSymbolicLink != true,
          values.isRegularFile == true,
          targetURL.resolvingSymlinksInPath().path.hasPrefix(mediaRoot + "/") else {
      throw MediaFailure("Media asset file is missing, invalid, or outside Media/.")
    }
    return targetURL
  }

  private static func makeMultiAsset(_ project: MovieProject, folder: URL) async throws -> Self {
    try project.validateV2()
    try project.edit.layout.validate()
    guard project.edit.volume.isFinite, (0...1).contains(project.edit.volume) else {
      throw MediaFailure("Invalid volume.")
    }

    let composition = AVMutableComposition()
    if project.clips.isEmpty {
      return Self(
        asset: composition,
        sources: [],
        audio: nil,
        extraAudio: [],
        audioTracks: [],
        duration: .zero,
        visualSegments: [],
        multiSegments: [],
        isCameraOnly: false,
        isMultiAsset: true,
        isEmpty: true
      )
    }

    let timelineDurationMs = project.computedTimelineDurationMs
    guard timelineDurationMs > 0 else {
      return Self(
        asset: composition,
        sources: [],
        audio: nil,
        extraAudio: [],
        audioTracks: [],
        duration: .zero,
        visualSegments: [],
        multiSegments: [],
        isCameraOnly: false,
        isMultiAsset: true,
        isEmpty: true
      )
    }
    let totalDuration = CMTime(value: timelineDurationMs, timescale: 1000)

    let assetsById = Dictionary(uniqueKeysWithValues: project.assets.map { ($0.id.lowercased(), $0) })

    // Cache loaded track metadata per relativeMediaPath inside this build call, backed by EditAssetCache.
    struct LoadedAssetInfo {
      let asset: AVURLAsset
      let videoTracks: [AVAssetTrack]
      let audioTracks: [AVAssetTrack]
      let videoTimeRanges: [CMPersistentTrackID: CMTimeRange]
      let videoTransforms: [CMPersistentTrackID: CGAffineTransform]
      let audioTimeRanges: [CMPersistentTrackID: CMTimeRange]
    }
    var loadedAssets: [String: LoadedAssetInfo] = [:]

    func loadAssetInfo(for projectAsset: ProjectAsset) async throws -> LoadedAssetInfo {
      guard let relPath = projectAsset.relativeMediaPath else {
        throw MediaFailure("Asset '\(projectAsset.label)' has no media file.")
      }
      if let cached = loadedAssets[relPath] { return cached }
      let fileURL = try validateAssetURL(relative: relPath, in: folder)
      let avAsset = await EditAssetCache.shared.asset(for: fileURL)
      let videoTracks = try await avAsset.loadTracks(withMediaType: .video)
      let audioTracks = try await avAsset.loadTracks(withMediaType: .audio)
      var vRanges: [CMPersistentTrackID: CMTimeRange] = [:]
      var vTransforms: [CMPersistentTrackID: CGAffineTransform] = [:]
      for track in videoTracks {
        vRanges[track.trackID] = try await track.load(.timeRange)
        vTransforms[track.trackID] = try await track.load(.preferredTransform)
      }
      var aRanges: [CMPersistentTrackID: CMTimeRange] = [:]
      for track in audioTracks {
        aRanges[track.trackID] = try await track.load(.timeRange)
      }
      let info = LoadedAssetInfo(
        asset: avAsset,
        videoTracks: videoTracks,
        audioTracks: audioTracks,
        videoTimeRanges: vRanges,
        videoTransforms: vTransforms,
        audioTimeRanges: aRanges
      )
      loadedAssets[relPath] = info
      return info
    }

    func resolveVideoTrack(for clip: TimelineClip, asset: ProjectAsset, info: LoadedAssetInfo) -> AVAssetTrack? {
      if let mapped = asset.tracks[clip.track],
         let exact = info.videoTracks.first(where: { $0.trackID == mapped.trackID }) {
        return exact
      }
      if clip.track == "camera",
         let mapped = asset.tracks["camera"],
         let exact = info.videoTracks.first(where: { $0.trackID == mapped.trackID }) {
        return exact
      }
      if clip.track == "screen",
         let mapped = asset.tracks["screen"],
         let exact = info.videoTracks.first(where: { $0.trackID == mapped.trackID }) {
        return exact
      }
      if let videoMapped = asset.tracks["video"],
         let exact = info.videoTracks.first(where: { $0.trackID == videoMapped.trackID }) {
        return exact
      }
      if let screenMapped = asset.tracks["screen"],
         let exact = info.videoTracks.first(where: { $0.trackID == screenMapped.trackID }) {
        return exact
      }
      if clip.track == "camera" && info.videoTracks.count >= 2 {
        return info.videoTracks[1]
      }
      return info.videoTracks.first
    }

    func resolveAudioTrack(for asset: ProjectAsset, info: LoadedAssetInfo) -> AVAssetTrack? {
      if let mapped = asset.tracks["audio"],
         let exact = info.audioTracks.first(where: { $0.trackID == mapped.trackID }) {
        return exact
      }
      return info.audioTracks.first
    }

    struct PlacedVisualInterval {
      let range: CMTimeRange
      let spec: MultiAssetLayerSpec
    }

    struct PackedVideoTrack {
      let track: AVMutableCompositionTrack
      var endTime: CMTime
    }

    struct PackedAudioTrack {
      let track: AVMutableCompositionTrack
      var endTime: CMTime
      var slices: [AudioSliceSpec]
    }

    var packedVideo: [PackedVideoTrack] = []
    var packedAudio: [PackedAudioTrack] = []
    var placedVisuals: [PlacedVisualInterval] = []
    var usedVideoTrackIDs: [CMPersistentTrackID] = []
    var usedVideoTrackSet = Set<CMPersistentTrackID>()

    let sortedClips = project.clips.sorted { lhs, rhs in
      if lhs.timelineStartMs != rhs.timelineStartMs {
        return lhs.timelineStartMs < rhs.timelineStartMs
      }
      if lhs.zIndex != rhs.zIndex {
        return lhs.zIndex < rhs.zIndex
      }
      let pL = MultiAssetLayerSpec.trackPriority(lhs.track)
      let pR = MultiAssetLayerSpec.trackPriority(rhs.track)
      if pL != pR { return pL < pR }
      return lhs.id < rhs.id
    }

    var boundaryTimes = Set<Int64>([0, timelineDurationMs])

    for clip in sortedClips {
      guard let projectAsset = assetsById[clip.assetId.lowercased()] else {
        throw MediaFailure("Clip references missing asset: \(clip.assetId).")
      }
      let clipStart = CMTime(value: clip.timelineStartMs, timescale: 1000)
      let clipEnd = CMTime(value: clip.timelineEndMs, timescale: 1000)
      let clipRange = CMTimeRange(start: clipStart, end: clipEnd)
      guard clipRange.duration > .zero else { continue }

      let isPlaceholder = clip.placeholder || projectAsset.kind == "ai_placeholder"
      let clipLabel = (clip.label?.isEmpty == false) ? clip.label! : projectAsset.label
      let clipDurationMs = clip.timelineEndMs - clip.timelineStartMs

      if projectAsset.kind == "image" {
        if clip.track != "audio", let rel = projectAsset.relativeMediaPath {
          let fileURL = try await ProjectStorageService.shared.validateMediaAssetPath(
            relative: rel,
            in: folder
          )
          boundaryTimes.insert(clip.timelineStartMs)
          boundaryTimes.insert(clip.timelineEndMs)
          placedVisuals.append(PlacedVisualInterval(
            range: clipRange,
            spec: MultiAssetLayerSpec(
              clipId: clip.id,
              track: clip.track,
              zIndex: clip.zIndex,
              fitMode: clip.fitMode,
              layerOverride: clip.layerOverride,
              sourceTrackID: nil,
              transform: .identity,
              placeholder: false,
              label: clipLabel,
              durationMs: clipDurationMs,
              imageURL: fileURL
            )
          ))
        }
        continue
      }

      if isPlaceholder {
        if clip.track != "audio" {
          boundaryTimes.insert(clip.timelineStartMs)
          boundaryTimes.insert(clip.timelineEndMs)
          placedVisuals.append(PlacedVisualInterval(
            range: clipRange,
            spec: MultiAssetLayerSpec(
              clipId: clip.id,
              track: clip.track,
              zIndex: clip.zIndex,
              fitMode: clip.fitMode,
              layerOverride: clip.layerOverride,
              sourceTrackID: nil,
              transform: .identity,
              placeholder: true,
              label: clipLabel,
              durationMs: clipDurationMs
            )
          ))
        }
        continue
      }

      let info = try await loadAssetInfo(for: projectAsset)
      let sourceRange = CMTimeRange(
        start: CMTime(value: clip.sourceStartMs, timescale: 1000),
        duration: min(
          CMTime(value: clip.sourceEndMs - clip.sourceStartMs, timescale: 1000),
          clipRange.duration
        )
      )

      // Video portion (skip audio-only track clips)
      if clip.track != "audio", let sourceVideo = resolveVideoTrack(for: clip, asset: projectAsset, info: info) {
        let available = info.videoTimeRanges[sourceVideo.trackID] ?? .invalid
        let clamped = CMTimeRangeGetIntersection(sourceRange, otherRange: available)
        if !clamped.isEmpty && clamped.isValid && clamped.duration > .zero {
          let destStart = clipStart + (clamped.start - sourceRange.start)
          let targetIdx = packedVideo.firstIndex(where: { $0.endTime <= destStart })
          let track: AVMutableCompositionTrack
          let resolvedIdx: Int
          if let idx = targetIdx {
            track = packedVideo[idx].track
            resolvedIdx = idx
          } else {
            guard let added = composition.addMutableTrack(
              withMediaType: .video,
              preferredTrackID: kCMPersistentTrackID_Invalid
            ) else {
              throw MediaFailure("Unable to allocate composition video track.")
            }
            added.preferredTransform = .identity
            packedVideo.append(PackedVideoTrack(track: added, endTime: .zero))
            resolvedIdx = packedVideo.count - 1
            track = added
          }
          try track.insertTimeRange(clamped, of: sourceVideo, at: destStart)
          let insertedRange = CMTimeRange(start: destStart, duration: clamped.duration)
          packedVideo[resolvedIdx].endTime = insertedRange.end
          if usedVideoTrackSet.insert(track.trackID).inserted {
            usedVideoTrackIDs.append(track.trackID)
          }
          let startMs = Int64((insertedRange.start.seconds * 1000).rounded())
          let endMs = Int64((insertedRange.end.seconds * 1000).rounded())
          boundaryTimes.insert(max(0, startMs))
          boundaryTimes.insert(min(timelineDurationMs, endMs))
          placedVisuals.append(PlacedVisualInterval(
            range: insertedRange,
            spec: MultiAssetLayerSpec(
              clipId: clip.id,
              track: clip.track,
              zIndex: clip.zIndex,
              fitMode: clip.fitMode,
              layerOverride: clip.layerOverride,
              sourceTrackID: track.trackID,
              transform: info.videoTransforms[sourceVideo.trackID] ?? .identity,
              placeholder: false,
              label: clipLabel,
              durationMs: clipDurationMs
            )
          ))
        }
      }

      // Audio portion (honors per-clip muted and volume)
      if !clip.muted, clip.volume > 0, let sourceAudio = resolveAudioTrack(for: projectAsset, info: info) {
        let available = info.audioTimeRanges[sourceAudio.trackID] ?? .invalid
        let clamped = CMTimeRangeGetIntersection(sourceRange, otherRange: available)
        if !clamped.isEmpty && clamped.isValid && clamped.duration > .zero {
          let destStart = clipStart + (clamped.start - sourceRange.start)
          let targetIdx = packedAudio.firstIndex(where: { $0.endTime <= destStart })
          let track: AVMutableCompositionTrack
          let resolvedIdx: Int
          if let idx = targetIdx {
            track = packedAudio[idx].track
            resolvedIdx = idx
          } else {
            guard let added = composition.addMutableTrack(
              withMediaType: .audio,
              preferredTrackID: kCMPersistentTrackID_Invalid
            ) else {
              throw MediaFailure("Unable to allocate composition audio track.")
            }
            packedAudio.append(PackedAudioTrack(track: added, endTime: .zero, slices: []))
            resolvedIdx = packedAudio.count - 1
            track = added
          }
          try track.insertTimeRange(clamped, of: sourceAudio, at: destStart)
          let insertedRange = CMTimeRange(start: destStart, duration: clamped.duration)
          packedAudio[resolvedIdx].endTime = insertedRange.end
          packedAudio[resolvedIdx].slices.append(AudioSliceSpec(
            range: insertedRange,
            volume: Float(clip.volume)
          ))
        }
      }
    }

    // Build deterministic non-overlapping instruction segments spanning [0, totalDuration].
    let sortedBoundaries = boundaryTimes.sorted()
    var multiSegments: [MultiAssetSegmentSpec] = []
    for i in 0..<(sortedBoundaries.count - 1) {
      let sMs = sortedBoundaries[i]
      let eMs = sortedBoundaries[i + 1]
      guard eMs > sMs else { continue }
      let segStart = CMTime(value: sMs, timescale: 1000)
      let segEnd = CMTime(value: eMs, timescale: 1000)
      let segMid = CMTime(value: (sMs + eMs) / 2, timescale: 1000)
      let active = placedVisuals
        .filter { $0.range.start <= segMid && $0.range.end > segMid }
        .map(\.spec)
        .sorted { lhs, rhs in
          if lhs.zIndex != rhs.zIndex { return lhs.zIndex < rhs.zIndex }
          let pL = MultiAssetLayerSpec.trackPriority(lhs.track)
          let pR = MultiAssetLayerSpec.trackPriority(rhs.track)
          if pL != pR { return pL < pR }
          return lhs.clipId < rhs.clipId
        }
      multiSegments.append(MultiAssetSegmentSpec(
        range: CMTimeRange(start: segStart, end: segEnd),
        layers: active
      ))
    }

    if composition.duration < totalDuration {
      composition.insertEmptyTimeRange(CMTimeRange(start: composition.duration, end: totalDuration))
    }

    let sources = usedVideoTrackIDs.map { SourceLayer(role: "multi", id: $0, transform: .identity) }
    let audioSpecs = packedAudio.map { AudioTrackSpec(track: $0.track, slices: $0.slices) }
    let extraAudio: [(track: AVCompositionTrack, volume: Float)] = audioSpecs.dropFirst().map { spec in
      (spec.track, spec.slices.first?.volume ?? 1.0)
    }

    return Self(
      asset: composition,
      sources: sources,
      audio: audioSpecs.first?.track,
      extraAudio: extraAudio,
      audioTracks: audioSpecs,
      duration: totalDuration,
      visualSegments: [],
      multiSegments: multiSegments,
      isCameraOnly: false,
      isMultiAsset: true,
      isEmpty: false
    )
  }

  private static func makeLegacy(_ project: MovieProject, _ url: URL, folder: URL) async throws -> Self {
    let edit = project.edit
    try edit.validate(project.duration)
    let original = await EditAssetCache.shared.asset(for: url)
    let video = try await original.loadTracks(withMediaType: .video)
    let sound = try await original.loadTracks(withMediaType: .audio)
    let composition = AVMutableComposition()
    // Recover precise frame boundaries from the millisecond project format.
    // Keep legacy cuts between frames and preserve the real end of the asset.
    func boundary(_ ms: Int64) -> CMTime {
      let originalTime = CMTime(value: ms, timescale: 1000)
      guard project.fps > 0, ms < project.duration else { return originalTime }
      let frame = (originalTime.seconds * project.fps).rounded()
      let seconds = frame / project.fps
      guard abs(seconds - originalTime.seconds) <= 0.001 else { return originalTime }
      return CMTime(seconds: seconds, preferredTimescale: 60000)
    }
    let spans = edit.ranges.map { pair -> CMTimeRange in
      let span = CMTimeRange(start: boundary(pair[0]), end: boundary(pair[1]))
      if span.duration > .zero { return span }
      return CMTimeRange(
        start: CMTime(value: pair[0], timescale: 1000),
        end: CMTime(value: pair[1], timescale: 1000)
      )
    }
    let duration = spans.reduce(CMTime.zero) { $0 + $1.duration }
    var sources: [SourceLayer] = []
    var audio: AVCompositionTrack?
    let videoRoles: [String]
    if project.flattened {
      videoRoles = ["screen"]
    } else if project.isCameraOnly {
      videoRoles = ["camera"]
    } else {
      videoRoles = ["screen", "camera"]
    }
    let roles = videoRoles + (project.channels > 0 ? ["audio"] : [])
    for role in roles {
      let isAudio = role == "audio"
      let candidates = isAudio ? sound : video
      guard let source = candidates.first(where: { $0.trackID == project.trackIDs[role] }),
            let track = composition.addMutableTrack(
              withMediaType: source.mediaType,
              preferredTrackID: kCMPersistentTrackID_Invalid
            ) else {
        throw MediaFailure("The \(role) track is missing or damaged.")
      }
      let available = try await source.load(.timeRange)
      var cursor = CMTime.zero
      for span in spans {
        let intersection = CMTimeRangeGetIntersection(span, otherRange: available)
        if !intersection.isEmpty && intersection.isValid {
          try track.insertTimeRange(intersection, of: source, at: cursor + (intersection.start - span.start))
        }
        cursor = cursor + span.duration
      }
      if isAudio {
        audio = track
      } else {
        sources.append(SourceLayer(
          role: role,
          id: track.trackID,
          transform: try await source.load(.preferredTransform)
        ))
      }
    }

    var visualSegments: [VisualSegmentSpec] = []
    var extraAudio: [(track: AVCompositionTrack, volume: Float)] = []
    if let clips = edit.visualClips, !clips.isEmpty {
      let fm = FileManager.default
      let visualsDir = folder.appendingPathComponent("Media/Visuals").resolvingSymlinksInPath()
      let sortedClips = clips.sorted { $0.timelineStartMs < $1.timelineStartMs }
      var visualVideoTrack: AVMutableCompositionTrack?
      struct PendingSlice {
        let clipIndex: Int
        let destStart: CMTime
        let clipAsset: AVURLAsset
        let clipVideoTrack: AVAssetTrack
        let videoRange: CMTimeRange
        let transform: CGAffineTransform
        let fitMode: String
        let clipAudioTrack: AVAssetTrack?
        let audioRange: CMTimeRange?
      }
      var pendingSlices: [PendingSlice] = []
      var clipAudioTracks: [Int: (AVMutableCompositionTrack, Float)] = [:]

      for (clipIndex, clip) in sortedClips.enumerated() {
        let clipURL = folder.appendingPathComponent(clip.relativeMediaPath)
        let values = try? clipURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
        guard values?.isSymbolicLink != true,
              values?.isRegularFile == true,
              fm.isReadableFile(atPath: clipURL.path),
              clipURL.resolvingSymlinksInPath().path.hasPrefix(visualsDir.path + "/") else {
          throw MediaFailure("Visual clip '\(clip.label)' is missing or invalid.")
        }
        let clipAsset = await EditAssetCache.shared.asset(for: clipURL)
        guard let clipVideo = try await clipAsset.loadTracks(withMediaType: .video).first else {
          throw MediaFailure("Visual clip '\(clip.label)' has no video track.")
        }
        let videoAvailable = try await clipVideo.load(.timeRange)
        let clipTransform = try await clipVideo.load(.preferredTransform)
        let wantsAudio = !clip.muted && clip.volume > 0
        let clipAudio = wantsAudio ? try await clipAsset.loadTracks(withMediaType: .audio).first : nil
        let audioAvailable = if let clipAudio { try await clipAudio.load(.timeRange) } else { CMTimeRange.invalid }

        let clipStart = boundary(clip.timelineStartMs)
        let clipEnd = boundary(clip.timelineEndMs)
        let clipTimelineRange = clipEnd > clipStart
          ? CMTimeRange(start: clipStart, end: clipEnd)
          : CMTimeRange(
              start: CMTime(value: clip.timelineStartMs, timescale: 1000),
              end: CMTime(value: clip.timelineEndMs, timescale: 1000)
            )

        var cursor = CMTime.zero
        for span in spans {
          let overlap = CMTimeRangeGetIntersection(clipTimelineRange, otherRange: span)
          if !overlap.isEmpty && overlap.isValid && overlap.duration > .zero {
            let offsetInClip = overlap.start - clipTimelineRange.start
            let clipSourceStart = CMTime(value: clip.sourceStartMs, timescale: 1000) + offsetInClip
            let clipMaxDuration = CMTime(value: clip.sourceEndMs, timescale: 1000) - clipSourceStart
            if clipMaxDuration > .zero {
              let insertDuration = min(overlap.duration, clipMaxDuration)
              let requestedRange = CMTimeRange(start: clipSourceStart, duration: insertDuration)
              let clampedVideo = CMTimeRangeGetIntersection(requestedRange, otherRange: videoAvailable)
              if !clampedVideo.isEmpty && clampedVideo.isValid && clampedVideo.duration > .zero {
                let destStart = cursor + (overlap.start - span.start) + (clampedVideo.start - clipSourceStart)
                let clampedAudio: CMTimeRange?
                if audioAvailable.isValid {
                  let candidate = CMTimeRangeGetIntersection(requestedRange, otherRange: audioAvailable)
                  clampedAudio = (!candidate.isEmpty && candidate.isValid && candidate.duration > .zero) ? candidate : nil
                } else {
                  clampedAudio = nil
                }
                pendingSlices.append(PendingSlice(
                  clipIndex: clipIndex,
                  destStart: destStart,
                  clipAsset: clipAsset,
                  clipVideoTrack: clipVideo,
                  videoRange: clampedVideo,
                  transform: clipTransform,
                  fitMode: clip.fitMode,
                  clipAudioTrack: clipAudio,
                  audioRange: clampedAudio
                ))
              }
            }
          }
          cursor = cursor + span.duration
        }
      }

      if !pendingSlices.isEmpty {
        guard let vTrack = composition.addMutableTrack(
          withMediaType: .video,
          preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
          throw MediaFailure("Unable to create visual overlay track.")
        }
        vTrack.preferredTransform = .identity
        visualVideoTrack = vTrack
        pendingSlices.sort { $0.destStart < $1.destStart }
        var lastInsertedEnd = CMTime.zero
        for slice in pendingSlices {
          let intendedEnd = slice.destStart + slice.videoRange.duration
          let destStart = max(slice.destStart, lastInsertedEnd)
          let insertDuration = intendedEnd - destStart
          guard insertDuration > .zero else { continue }
          let startShift = destStart - slice.destStart
          let videoRange = CMTimeRange(
            start: slice.videoRange.start + startShift,
            duration: insertDuration
          )
          try vTrack.insertTimeRange(videoRange, of: slice.clipVideoTrack, at: destStart)
          let insertedRange = CMTimeRange(start: destStart, duration: insertDuration)
          lastInsertedEnd = insertedRange.end
          visualSegments.append(VisualSegmentSpec(
            range: insertedRange,
            trackID: vTrack.trackID,
            transform: slice.transform,
            fitMode: slice.fitMode
          ))
          if let clipAudio = slice.clipAudioTrack, let audioRange = slice.audioRange {
            let trimmedAudioDuration = audioRange.duration - startShift
            if trimmedAudioDuration > .zero {
              let clampedAudioRange = CMTimeRange(
                start: audioRange.start + startShift,
                duration: trimmedAudioDuration
              )
              let entry: (AVMutableCompositionTrack, Float)
              if let existing = clipAudioTracks[slice.clipIndex] {
                entry = existing
              } else {
                guard let aTrack = composition.addMutableTrack(
                  withMediaType: .audio,
                  preferredTrackID: kCMPersistentTrackID_Invalid
                ) else {
                  throw MediaFailure("Unable to create visual audio track.")
                }
                let volume = Float(sortedClips[slice.clipIndex].volume)
                entry = (aTrack, volume)
                clipAudioTracks[slice.clipIndex] = entry
                extraAudio.append((track: aTrack, volume: volume))
              }
              try entry.0.insertTimeRange(clampedAudioRange, of: clipAudio, at: destStart)
            }
          }
        }
        if let visualVideoTrack, !visualSegments.isEmpty {
          sources.append(SourceLayer(role: "visual", id: visualVideoTrack.trackID, transform: .identity))
        }
      }
    }

    guard composition.duration > .zero else { throw MediaFailure("No media in this selection.") }
    if composition.duration < duration {
      composition.insertEmptyTimeRange(CMTimeRange(start: composition.duration, end: duration))
    }
    return Self(
      asset: composition,
      sources: sources,
      audio: audio,
      extraAudio: extraAudio,
      audioTracks: [],
      duration: duration,
      visualSegments: visualSegments,
      multiSegments: [],
      isCameraOnly: project.isCameraOnly,
      isMultiAsset: false,
      isEmpty: false
    )
  }

  func video(_ layout: CanvasLayout, height: Int, fps: Int = 30) -> AVVideoComposition {
    let video = AVMutableVideoComposition()
    video.customVideoCompositorClass = EditorCompositor.self
    video.renderSize = layout.size(shortSide: height)
    video.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, fps)))
    if isMultiAsset {
      let instructions: [FrameInstruction] = multiSegments.map { segment in
        FrameInstruction(
          sources,
          layout,
          segment.range,
          multiLayers: segment.layers
        )
      }
      video.instructions = instructions.isEmpty
        ? [FrameInstruction(sources, layout, CMTimeRange(start: .zero, duration: max(duration, CMTime(value: 1, timescale: 30))), multiLayers: [])]
        : instructions
    } else if visualSegments.isEmpty {
      video.instructions = [FrameInstruction(sources, layout, duration)]
    } else {
      let baseSources = sources.filter { $0.role != "visual" }
      var instructions: [FrameInstruction] = []
      var cursor = CMTime.zero
      for segment in visualSegments.sorted(by: { $0.range.start < $1.range.start }) {
        let segStart = max(cursor, segment.range.start)
        let segEnd = min(duration, segment.range.end)
        if segStart > cursor {
          instructions.append(FrameInstruction(
            baseSources,
            layout,
            CMTimeRange(start: cursor, end: segStart),
            cameraOnlyNoVisual: isCameraOnly,
            isCameraOnly: isCameraOnly
          ))
        }
        if segEnd > segStart {
          let activeSources = baseSources + [
            SourceLayer(role: "visual", id: segment.trackID, transform: segment.transform)
          ]
          instructions.append(FrameInstruction(
            activeSources,
            layout,
            CMTimeRange(start: segStart, end: segEnd),
            activeVisualTrackID: segment.trackID,
            visualFitMode: segment.fitMode,
            cameraOnlyNoVisual: false,
            isCameraOnly: isCameraOnly
          ))
          cursor = segEnd
        }
      }
      if cursor < duration {
        instructions.append(FrameInstruction(
          baseSources,
          layout,
          CMTimeRange(start: cursor, end: duration),
          cameraOnlyNoVisual: isCameraOnly,
          isCameraOnly: isCameraOnly
        ))
      }
      video.instructions = instructions.isEmpty
        ? [FrameInstruction(baseSources, layout, duration)]
        : instructions
    }
    video.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
    video.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
    video.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
    return video
  }

  func mix(_ edit: EditState) -> AVAudioMix? {
    if isMultiAsset {
      guard !audioTracks.isEmpty else { return nil }
      let mix = AVMutableAudioMix()
      let master: Float = edit.muted ? 0 : Float(edit.volume)
      var parameters: [AVAudioMixInputParameters] = []
      for spec in audioTracks {
        let params = AVMutableAudioMixInputParameters(track: spec.track)
        let ordered = spec.slices.sorted { $0.range.start < $1.range.start }
        params.setVolume(0, at: .zero)
        for (idx, slice) in ordered.enumerated() {
          params.setVolume(master * slice.volume, at: slice.range.start)
          let nextStartsImmediately = idx + 1 < ordered.count && ordered[idx + 1].range.start <= slice.range.end
          if !nextStartsImmediately && slice.range.end < duration {
            params.setVolume(0, at: slice.range.end)
          }
        }
        parameters.append(params)
      }
      mix.inputParameters = parameters
      return mix
    }

    guard audio != nil || !extraAudio.isEmpty else { return nil }
    let mix = AVMutableAudioMix()
    var parameters: [AVAudioMixInputParameters] = []
    if let audio {
      let params = AVMutableAudioMixInputParameters(track: audio)
      params.setVolume(edit.muted ? 0 : Float(edit.volume), at: .zero)
      parameters.append(params)
    }
    for (track, volume) in extraAudio {
      let params = AVMutableAudioMixInputParameters(track: track)
      params.setVolume(edit.muted ? 0 : volume, at: .zero)
      parameters.append(params)
    }
    mix.inputParameters = parameters
    return mix
  }
}
