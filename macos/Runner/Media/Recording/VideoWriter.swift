import AVFoundation

final class VideoWriter {
  private let writer: AVAssetWriter
  private let video: AVAssetWriterInput
  private let audio: AVAssetWriterInput
  private let adaptor: AVAssetWriterInputPixelBufferAdaptor
  let start: CMTime
  private(set) var lastVideo = CMTime.invalid
  private(set) var lastAudio = CMTime.invalid
  private(set) var dropped = 0
  private(set) var written = 0

  init(start: CMTime, directory: URL? = nil) throws {
    self.start = start
    let folder = try directory ?? FileManager.default.url(for: .applicationSupportDirectory,
      in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("FrameCast/Recordings")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let stamp = Date().ISO8601Format().replacingOccurrences(of: ":", with: "-")
    let url = folder.appendingPathComponent("FrameCast-\(stamp)-\(UUID().uuidString.prefix(8)).mov")
    writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let size = VideoLayout().canvas.size
    video = AVAssetWriterInput(mediaType: .video, outputSettings: [
      AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
      AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
      AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 14_000_000,
        AVVideoExpectedSourceFrameRateKey: 30, AVVideoMaxKeyFrameIntervalKey: 60]
    ])
    audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
      AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000,
      AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192000
    ])
    adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
    for input in [video, audio] {
      input.expectsMediaDataInRealTime = true
      guard writer.canAdd(input) else { throw MediaFailure("Unsupported recording format.") }
      writer.add(input)
    }
    guard writer.startWriting() else { throw failure }
    writer.startSession(atSourceTime: start)
    #if DEBUG
    NSLog("Recording %@", url.path)
    #endif
  }

  private var failure: Error {
    writer.error ?? MediaFailure("Recording failed. Check available disk space.")
  }

  func append(_ frame: CVPixelBuffer, at time: CMTime) throws {
    guard writer.status == .writing else { throw failure }
    guard time >= start, !lastVideo.isValid || time > lastVideo else { return }
    guard video.isReadyForMoreMediaData else { dropped += 1; return }
    guard adaptor.append(frame, withPresentationTime: time) else { throw failure }
    lastVideo = time
    written += 1
  }

  func append(_ sample: CMSampleBuffer, at time: CMTime) throws {
    guard writer.status == .writing else { throw failure }
    guard time >= start, !lastAudio.isValid || time > lastAudio else { return }
    guard audio.isReadyForMoreMediaData else { dropped += 1; return }
    var timing = CMSampleTimingInfo()
    guard CMSampleBufferGetSampleTimingInfo(sample, at: 0, timingInfoOut: &timing) == noErr
    else { throw MediaFailure("Invalid microphone timing.") }
    timing.presentationTimeStamp = time
    timing.decodeTimeStamp = .invalid
    var copy: CMSampleBuffer?
    guard CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sample,
      sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &copy) == noErr,
      let copy, audio.append(copy) else { throw failure }
    lastAudio = time
  }

  func finish() async throws -> RecordingResult {
    guard writer.status == .writing else { throw failure }
    video.markAsFinished()
    audio.markAsFinished()
    await writer.finishWriting()
    guard writer.status == .completed else { throw failure }
    let asset = AVURLAsset(url: writer.outputURL)
    let duration = try await asset.load(.duration)
    guard duration.isNumeric, duration.seconds > 0, try await asset.load(.isPlayable),
          try await !asset.loadTracks(withMediaType: .video).isEmpty,
          try await !asset.loadTracks(withMediaType: .audio).isEmpty else {
      throw MediaFailure("The movie needs both video and microphone audio. Check devices and record longer.")
    }
    return RecordingResult(path: writer.outputURL.path, durationMs: Int64(duration.seconds * 1000))
  }
}
