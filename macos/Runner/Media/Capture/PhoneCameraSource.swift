import AVFoundation
import VideoToolbox

/// Decodes the phone's H.264 frames, turns them upright and hands them to the preview.
/// All state is confined to queue. Nothing is decoded while no preview is attached.
final class PhoneCameraSource: @unchecked Sendable {
  /// Frames of 1/30 second. Later frames than this are not in the recording.
  static let delay: Int64 = 15

  private let queue = DispatchQueue(label: "RECedit.phoneCamera", qos: .userInitiated)
  private var frames: FrameSynchronizer?
  private var format: CMVideoFormatDescription?
  private var decoder: VTDecompressionSession?
  private var rotator: VTPixelRotationSession?
  private var pool: CVPixelBufferPool?
  private var poolSize = CGSize.zero
  private var rotation = 0
  private var rotationLocked = false
  private var needsKey = true
  private let requestKey: @Sendable () -> Void

  init(requestKey: @escaping @Sendable () -> Void) { self.requestKey = requestKey }

  func attach(_ frames: FrameSynchronizer) {
    queue.async {
      self.frames = frames
      self.rotationLocked = false
      self.needsKey = true
      self.requestKey()
    }
  }

  func detach() {
    queue.async {
      self.frames = nil
      self.closeDecoder()
    }
  }

  /// The movie track has one size, so a turned phone must not change it mid-recording.
  func lockRotation() { queue.async { self.rotationLocked = true } }

  func disconnected(_ message: String) {
    queue.async { self.frames?.phoneLeft(message) }
  }

  /// The phone is back with a new stream, which needs a full picture first.
  func reconnected() {
    queue.async {
      self.needsKey = true
      if self.frames != nil { self.requestKey() }
    }
  }

  func configure(rotation: Int, sps: Data, pps: Data) {
    queue.async {
      // Half a turn keeps the size, and the other camera of a phone needs it.
      if !self.rotationLocked || rotation % 180 == self.rotation % 180 { self.rotation = rotation }
      var next: CMVideoFormatDescription?
      let status = sps.withUnsafeBytes { (s: UnsafeRawBufferPointer) in
        pps.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
          CMVideoFormatDescriptionCreateFromH264ParameterSets(
            allocator: nil, parameterSetCount: 2,
            parameterSetPointers: [s.bindMemory(to: UInt8.self).baseAddress!,
                                   p.bindMemory(to: UInt8.self).baseAddress!],
            parameterSetSizes: [sps.count, pps.count], nalUnitHeaderLength: 4,
            formatDescriptionOut: &next)
        }
      }
      guard status == noErr, let next else { NSLog("Phone video format refused: %d", status); return }
      if let format = self.format, CMFormatDescriptionEqual(format, otherFormatDescription: next) { return }
      self.format = next
      self.closeDecoder()
    }
  }

  func video(_ data: Data, key: Bool, at time: CMTime) {
    queue.async { [self] in
      guard let frames, let format else { return }
      if needsKey, !key { return }
      do {
        let session = try decoder ?? makeDecoder(format)
        decoder = session
        let image = try decode(data, session, format)
        needsKey = false
        frames.video(try upright(image), at: time, camera: true)
      } catch {
        // A damaged frame spoils the ones that depend on it. Start again from a full picture.
        NSLog("Phone frame skipped: %@", error.localizedDescription)
        closeDecoder()
        requestKey()
      }
    }
  }

  private func closeDecoder() {
    if let decoder { VTDecompressionSessionInvalidate(decoder) }
    decoder = nil
    needsKey = true
  }

  private func makeDecoder(_ format: CMVideoFormatDescription) throws -> VTDecompressionSession {
    let attributes: [CFString: Any] = [
      kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
      kCVPixelBufferMetalCompatibilityKey: true,
      kCVPixelBufferIOSurfacePropertiesKey: [:] as NSDictionary,
    ]
    var session: VTDecompressionSession?
    let status = VTDecompressionSessionCreate(
      allocator: nil, formatDescription: format, decoderSpecification: nil,
      imageBufferAttributes: attributes as CFDictionary, outputCallback: nil,
      decompressionSessionOut: &session)
    guard status == noErr, let session else { throw MediaFailure("Cannot decode the phone video (\(status)).") }
    VTSessionSetProperty(session, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
    return session
  }

  private func decode(_ data: Data, _ session: VTDecompressionSession,
                      _ format: CMVideoFormatDescription) throws -> CVPixelBuffer {
    var block: CMBlockBuffer?
    var sample: CMSampleBuffer?
    var size = data.count
    guard size > 0,
          CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: size, blockAllocator: nil,
            customBlockSource: nil, offsetToData: 0, dataLength: size,
            flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr, let block,
          data.withUnsafeBytes({
            CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block,
                                          offsetIntoDestination: 0, dataLength: size)
          }) == noErr,
          CMSampleBufferCreateReady(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1,
            sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1,
            sampleSizeArray: &size, sampleBufferOut: &sample) == noErr, let sample else {
      throw MediaFailure("Cannot read a phone frame.")
    }
    // No asynchronous flag: the handler runs before this call returns.
    var image: CVPixelBuffer?
    var result = noErr
    let status = VTDecompressionSessionDecodeFrame(
      session, sampleBuffer: sample, flags: [], infoFlagsOut: nil
    ) { code, _, buffer, _, _ in
      result = code
      image = buffer
    }
    guard status == noErr, result == noErr, let image else {
      throw MediaFailure("Phone frame decoding failed (\(status), \(result)).")
    }
    return image
  }

  private func upright(_ image: CVPixelBuffer) throws -> CVPixelBuffer {
    let turn: CFString
    switch rotation {
    case 90: turn = kVTRotation_CW90
    case 180: turn = kVTRotation_180
    case 270: turn = kVTRotation_CCW90
    default: return image
    }
    if rotator == nil { VTPixelRotationSessionCreate(nil, &rotator) }
    let width = CVPixelBufferGetWidth(image), height = CVPixelBufferGetHeight(image)
    let size = rotation == 180 ? CGSize(width: width, height: height) : CGSize(width: height, height: width)
    if pool == nil || poolSize != size {
      let attributes: [CFString: Any] = [
        kCVPixelBufferWidthKey: Int(size.width),
        kCVPixelBufferHeightKey: Int(size.height),
        kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        kCVPixelBufferMetalCompatibilityKey: true,
        kCVPixelBufferIOSurfacePropertiesKey: [:] as NSDictionary,
      ]
      pool = nil
      CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
      poolSize = size
    }
    var output: CVPixelBuffer?
    guard let rotator, let pool,
          CVPixelBufferPoolCreatePixelBuffer(nil, pool, &output) == kCVReturnSuccess, let output else {
      throw MediaFailure("Cannot allocate a phone picture.")
    }
    VTSessionSetProperty(rotator, key: kVTPixelRotationPropertyKey_Rotation, value: turn)
    let status = VTPixelRotationSessionRotateImage(rotator, image, output)
    guard status == noErr else { throw MediaFailure("Cannot turn the phone picture (\(status)).") }
    CVBufferPropagateAttachments(image, output)
    return output
  }
}
