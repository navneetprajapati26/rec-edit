import CoreImage

enum BackgroundAsset {
  static func url(_ id: String) -> URL {
    FileManager.default.urls(for: .applicationSupportDirectory,in: .userDomainMask)[0]
      .appendingPathComponent("FrameCast/Backgrounds").appendingPathComponent(id)
  }
}

final class LayerRenderer {
  private var background: (id: String, image: CIImage)?
  let context = CIContext(options: [.cacheIntermediates: false])
  private var masks: [String: CIImage] = [:]

  private func color(_ hex: String) -> CIColor {
    let rgb = UInt32(hex, radix: 16) ?? 0
    return CIColor(red: CGFloat((rgb >> 16) & 255)/255, green: CGFloat((rgb >> 8) & 255)/255,
      blue: CGFloat(rgb & 255)/255, alpha: 1, colorSpace: VideoLayout.space)!
  }

  private func mask(_ rect: CGRect, _ radius: CGFloat, _ canvas: CGRect) throws -> CIImage {
    let key = "\(rect)-\(radius)-\(canvas)"
    if let cached = masks[key] { return cached }
    guard let rounded = CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
      "inputExtent": CIVector(cgRect: rect), "inputRadius": radius, "inputColor": CIColor.white
    ])?.outputImage else { throw MediaFailure("Unable to create rounded mask.") }
    let result = rounded.composited(over: CIImage(color: .black)).cropped(to: canvas)
    if masks.count >= 12 { masks.removeAll() }
    masks[key] = result
    return result
  }

  private func place(_ image: CIImage, style: LayerStyle, layout: CanvasLayout,
                     over base: CIImage, canvas: CGRect) throws -> CIImage {
    guard style.visible else { return base }
    var image = image
    if let c=style.crop {
      let r=image.extent
      image=image.cropped(to:CGRect(x:r.minX+c[0]*r.width,y:r.minY+c[3]*r.height,
        width:r.width*(1-c[0]-c[2]),height:r.height*(1-c[1]-c[3])))
    }
    let scale = canvas.width/layout.width
    var box = CGRect(x: style.x * scale, y: canvas.height - (style.y + style.height) * scale,
                     width: style.width * scale, height: style.height * scale)
    if style.shape == "circle" {
      let side = min(box.width, box.height)
      box = CGRect(x: box.midX-side/2, y: box.midY-side/2, width: side, height: side)
    }
    let half = min(box.width,box.height)/2
    let radius = style.shape == "circle" ? half : style.shape == "rectangle" ? 0 : min(half,style.radius*scale)
    let stroke = min(max(0, half-1), style.border*scale)
    let inner = box.insetBy(dx: stroke, dy: stroke)
    let pad = min(max(0,half-stroke-0.5),style.padding*scale)
    let content = inner.insetBy(dx: pad, dy: pad)
    let target = VideoLayout().placement(image.extent.size, in: content, fill: style.fill)
    let zoom = target.width/image.extent.width
    let transform = CGAffineTransform(translationX: style.mirror ? target.maxX : target.minX, y: target.minY)
      .scaledBy(x: style.mirror ? -zoom : zoom, y: zoom)
      .translatedBy(x: -image.extent.minX, y: -image.extent.minY)
    let source = image.transformed(by: transform).cropped(to: content)
    let matte = CIImage(color: color(style.matte)).cropped(to: inner)
    var layer = source.composited(over: matte)
    if stroke > 0 {
      layer = layer.applyingFilter("CIBlendWithMask", parameters: [
        kCIInputBackgroundImageKey: CIImage(color: color(style.borderColor)).cropped(to: box),
        kCIInputMaskImageKey: try mask(inner,max(0,radius-stroke),canvas)])
    }
    let bounds = !style.fill && stroke == 0 && pad == 0 && style.matte == layout.color && layout.gradient == nil
      ? target : box
    let strength = style.opacity ?? 1
    let alpha = try mask(bounds,radius,canvas).applyingFilter("CIColorMatrix",parameters:[
      "inputRVector":CIVector(x:strength,y:0,z:0,w:0),"inputGVector":CIVector(x:0,y:strength,z:0,w:0),
      "inputBVector":CIVector(x:0,y:0,z:strength,w:0)])
    return layer.applyingFilter("CIBlendWithMask", parameters: [
      kCIInputBackgroundImageKey: base, kCIInputMaskImageKey: alpha
    ]).cropped(to: canvas)
  }

  func draw(_ layout: CanvasLayout, screen: CIImage?, camera: CIImage?, into buffer: CVPixelBuffer) throws {
    let canvas = CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
    var image = CIImage(color: color(layout.color)).cropped(to: canvas)
    if let gradient = layout.gradient, let ramp = CIFilter(name: "CILinearGradient", parameters: [
      "inputPoint0": CIVector(x: 0,y: canvas.height), "inputPoint1": CIVector(x: canvas.width,y: 0),
      "inputColor0": color(layout.color), "inputColor1": color(gradient)])?.outputImage {
      image = ramp.cropped(to: canvas)
    }
    if let id = layout.imageID {
      if background?.id != id {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true,kCGImageSourceThumbnailMaxPixelSize: 4096]
        guard UUID(uuidString: id) != nil, let source = CGImageSourceCreateWithURL(BackgroundAsset.url(id) as CFURL,nil),
              let photo = CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary) else {
          throw MediaFailure("Background image missing. Select a new image or clear the background.")
        }
        background = (id, CIImage(cgImage: photo))
      }
      if let photo = background?.image {
        let rect = VideoLayout().placement(photo.extent.size,in: canvas,fill: true)
        let factor = rect.width/photo.extent.width
        image = photo.transformed(by: CGAffineTransform(translationX: rect.minX,y: rect.minY)
          .scaledBy(x: factor,y: factor)).cropped(to: canvas).composited(over: image)
      }
    } else { background = nil }
    if let screen { image = try place(screen,style: layout.screen,layout: layout,over: image,canvas: canvas) }
    if let camera { image = try place(camera,style: layout.camera,layout: layout,over: image,canvas: canvas) }
    context.render(image, to: buffer, bounds: canvas, colorSpace: VideoLayout.space)
    CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, VideoLayout.space, .shouldPropagate)
  }
}
