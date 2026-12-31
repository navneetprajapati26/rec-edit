import CoreImage
import AVFoundation

struct MediaFailure: LocalizedError, CustomStringConvertible {
  let errorDescription: String?
  init(_ message: String) { errorDescription = message }
  /// Pigeon sends this as the error code, and only the type name as its message.
  var description: String { errorDescription ?? "Media operation failed." }
}

final class VideoCompositor {
  private let renderer = LayerRenderer()
  var layout: CanvasLayout
  private let pool: CVPixelBufferPool

  init(layout: CanvasLayout = .init()) throws {
    self.layout = layout
    let size = layout.size(shortSide: 1080)
    let attributes: [CFString: Any] = [
      kCVPixelBufferWidthKey: Int(size.width),
      kCVPixelBufferHeightKey: Int(size.height),
      kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
      kCVPixelBufferMetalCompatibilityKey: true,
      kCVPixelBufferIOSurfacePropertiesKey: [:] as NSDictionary
    ]
    var created: CVPixelBufferPool?
    guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &created) == 0,
          let created else { throw MediaFailure("Cannot allocate the video buffer pool.") }
    pool = created
  }

  func render(screen: CVPixelBuffer?, camera: CVPixelBuffer) throws -> CVPixelBuffer? {
    var buffer: CVPixelBuffer?
    let limit = [kCVPixelBufferPoolAllocationThresholdKey: 9] as CFDictionary
    let status = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, pool, limit, &buffer)
    if status == kCVReturnWouldExceedAllocationThreshold { return nil }
    guard let buffer else { throw MediaFailure("Video buffer allocation failed.") }
    try renderer.draw(layout, screen: screen.map { CIImage(cvPixelBuffer: $0) },
                      camera: CIImage(cvPixelBuffer: camera), into: buffer)
    return buffer
  }
}
