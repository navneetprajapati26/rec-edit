import CoreImage
import AVFoundation

struct MediaFailure: LocalizedError {
  let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

final class VideoCompositor {
  private let layout = VideoLayout()
  private let context = CIContext(options: [.cacheIntermediates: false])
  private lazy var background = CIImage(color: layout.background).cropped(to: layout.canvas)
  private var masks: [String: (CGRect, CIImage)] = [:]
  private let pool: CVPixelBufferPool

  init() throws {
    let attributes: [CFString: Any] = [
      kCVPixelBufferWidthKey: Int(layout.canvas.width),
      kCVPixelBufferHeightKey: Int(layout.canvas.height),
      kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
      kCVPixelBufferMetalCompatibilityKey: true,
      kCVPixelBufferIOSurfacePropertiesKey: [:] as NSDictionary
    ]
    var created: CVPixelBufferPool?
    guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &created) == 0,
          let created else { throw MediaFailure("Cannot allocate the video buffer pool.") }
    pool = created
  }

  private func layer(_ buffer: CVPixelBuffer, camera: Bool, over base: CIImage) throws -> CIImage {
    let image = CIImage(cvPixelBuffer: buffer)
    let box = layout.coreImageRect(camera ? layout.camera : layout.screen)
    let target = layout.placement(image.extent.size, in: box, fill: camera)
    let rect = camera ? box : target
    let key = camera ? "camera" : "screen"
    if masks[key]?.0 != rect {
      guard let mask = CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
        "inputExtent": CIVector(cgRect: rect), "inputRadius": layout.radius,
        "inputColor": CIColor.white
      ])?.outputImage else { throw MediaFailure("Cannot create rounded mask.") }
      masks[key] = (rect, mask.composited(over: CIImage(color: .black)).cropped(to: layout.canvas))
    }
    let scale = target.width / image.extent.width
    let placed = image.transformed(by: CGAffineTransform(translationX: target.minX, y: target.minY)
      .scaledBy(x: scale, y: scale)).cropped(to: rect)
    return placed.applyingFilter("CIBlendWithMask", parameters: [
      kCIInputBackgroundImageKey: base, kCIInputMaskImageKey: masks[key]!.1
    ]).cropped(to: layout.canvas)
  }

  func render(screen: CVPixelBuffer, camera: CVPixelBuffer) throws -> CVPixelBuffer? {
    var buffer: CVPixelBuffer?
    let limit = [kCVPixelBufferPoolAllocationThresholdKey: 9] as CFDictionary
    let status = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, pool, limit, &buffer)
    if status == kCVReturnWouldExceedAllocationThreshold { return nil }
    guard let buffer else { throw MediaFailure("Video buffer allocation failed.") }
    let desktop = try layer(screen, camera: false, over: background)
    let output = try layer(camera, camera: true, over: desktop)
    context.render(output, to: buffer, bounds: layout.canvas, colorSpace: VideoLayout.space)
    CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, VideoLayout.space, .shouldPropagate)
    return buffer
  }
}
