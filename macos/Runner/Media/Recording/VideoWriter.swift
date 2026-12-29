import AVFoundation

final class VideoWriter {
  private let writer: AVAssetWriter
  private let video: AVAssetWriterInput?
  private let audio: AVAssetWriterInput
  private let adaptor: AVAssetWriterInputPixelBufferAdaptor?
  private let camera: AVAssetWriterInput?
  private let cameraAdaptor: AVAssetWriterInputPixelBufferAdaptor?
  private let cameraOnly: Bool
  private let cameraFollows: Bool
  private let screenOnly: Bool
  private var offsets: [String: Double] = [:]
  private let projectID: String?
  private let targetAssetID: String?
  private let storage: ProjectStorageService
  let start: CMTime
  private(set) var lastVideo = CMTime.invalid
  private(set) var lastAudio = CMTime.invalid
  private var lastCamera = CMTime.invalid
  private var lastAudioEnd = CMTime.invalid
  private var audioAnchorPTS = CMTime.invalid
  private var audioSamplesWritten: Int64 = 0
  private var audioSampleRate: CMTimeScale = 48000
  private(set) var dropped = 0
  private(set) var written = 0

  init(
    start: CMTime,
    directory: URL,
    screenSize: CGSize = CGSize(width: 1920, height: 1080),
    cameraSize: CGSize = CGSize(width: 1280, height: 720),
    projectID: String? = nil,
    targetAssetID: String? = nil,
    storage: ProjectStorageService = .shared,
    cameraOnly: Bool = false,
    screenOnly: Bool = false,
    cameraFollows: Bool = false
  ) throws {
    precondition(!(cameraOnly && screenOnly), "Cannot be both cameraOnly and screenOnly.")
    self.start = start
    self.projectID = projectID
    self.targetAssetID = targetAssetID
    self.storage = storage
    self.cameraOnly = cameraOnly
    self.cameraFollows = cameraFollows
    self.screenOnly = screenOnly
    let filename: String
    if let targetAssetID {
      filename = "\(targetAssetID).mov"
    } else if projectID != nil {
      filename = "sources.mov"
    } else {
      filename = UUID().uuidString + ".mov"
    }
    let url = directory.appendingPathComponent(filename)
    writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    writer.movieFragmentInterval = CMTime(seconds: 5, preferredTimescale: 600)
    func input(_ size: CGSize) -> AVAssetWriterInput {
      let width = max(2, Int(size.width) / 2 * 2)
      let height = max(2, Int(size.height) / 2 * 2)
      return AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: width,
        AVVideoHeightKey: height,
        AVVideoColorPropertiesKey: [
          AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
          AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
          AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
        ],
        AVVideoCompressionPropertiesKey: [
          AVVideoAverageBitRateKey: min(60_000_000, max(5_000_000, width * height * 8)),
          AVVideoExpectedSourceFrameRateKey: 30,
          AVVideoMaxKeyFrameIntervalKey: 60,
        ],
      ])
    }
    if cameraOnly {
      video = nil
      adaptor = nil
    } else {
      let screenInput = input(screenSize)
      video = screenInput
      adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: screenInput, sourcePixelBufferAttributes: nil)
    }
    if screenOnly {
      camera = nil
      cameraAdaptor = nil
    } else {
      let cameraInput = input(cameraSize)
      camera = cameraInput
      cameraAdaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: cameraInput, sourcePixelBufferAttributes: nil)
    }
    audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
      AVFormatIDKey: kAudioFormatMPEG4AAC,
      AVSampleRateKey: 48000,
      AVNumberOfChannelsKey: 2,
      AVEncoderBitRateKey: 192000,
    ])
    for input in [video, camera, audio].compactMap({ $0 }) {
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

  func append(
    _ frame: CVPixelBuffer?,
    webcam: CVPixelBuffer?,
    at time: CMTime,
    screenTime: CMTime? = nil,
    cameraTime: CMTime? = nil
  ) throws {
    guard writer.status == .writing else { throw failure }
    guard time >= start, !lastVideo.isValid || time > lastVideo else { return }
    if cameraFollows {
      // Only the screen here. The camera comes through appendCamera.
      guard let video, let adaptor, let frame else { return }
      guard video.isReadyForMoreMediaData else { dropped += 1; return }
      guard adaptor.append(frame, withPresentationTime: time) else { throw failure }
      if !lastVideo.isValid { offsets["screen"] = ((screenTime ?? time) - start).seconds }
    } else if cameraOnly {
      guard let camera, let cameraAdaptor, let webcam else { throw MediaFailure("Missing camera frame.") }
      guard camera.isReadyForMoreMediaData else { dropped += 1; return }
      guard cameraAdaptor.append(webcam, withPresentationTime: time) else { throw failure }
      if !lastVideo.isValid {
        offsets["camera"] = ((cameraTime ?? time) - start).seconds
      }
    } else if screenOnly {
      guard let video, let adaptor, let frame else { throw MediaFailure("Missing screen frame.") }
      guard video.isReadyForMoreMediaData else { dropped += 1; return }
      guard adaptor.append(frame, withPresentationTime: time) else { throw failure }
      if !lastVideo.isValid {
        offsets["screen"] = ((screenTime ?? time) - start).seconds
      }
    } else {
      guard let video, let adaptor, let frame, let camera, let cameraAdaptor, let webcam else {
        throw MediaFailure("Missing screen or camera frame.")
      }
      guard video.isReadyForMoreMediaData, camera.isReadyForMoreMediaData else { dropped += 1; return }
      guard adaptor.append(frame, withPresentationTime: time),
            cameraAdaptor.append(webcam, withPresentationTime: time) else { throw failure }
      if !lastVideo.isValid {
        offsets["screen"] = ((screenTime ?? time) - start).seconds
        offsets["camera"] = ((cameraTime ?? time) - start).seconds
      }
    }
    lastVideo = time
    written += 1
  }

  /// Writes the camera track on its own, for a camera whose frames arrive late. The movie
  /// keeps screen and camera in separate tracks, so one may be written behind the other.
  /// At the end, `waiting` gives a busy encoder up to a second, so that no last frame is dropped.
  func appendCamera(_ image: CVPixelBuffer, at time: CMTime, cameraTime: CMTime, waiting: Bool = false) throws {
    guard writer.status == .writing else { throw failure }
    guard time >= start, !lastCamera.isValid || time > lastCamera else { return }
    guard let camera, let cameraAdaptor else { throw MediaFailure("Missing camera track.") }
    if waiting {
      for _ in 0..<200 where !camera.isReadyForMoreMediaData && writer.status == .writing { usleep(5000) }
    }
    guard camera.isReadyForMoreMediaData else { dropped += 1; return }
    // Recording starts between two ticks. A gap before the first frame would play as black.
    guard cameraAdaptor.append(image, withPresentationTime: lastCamera.isValid ? time : start) else { throw failure }
    if !lastCamera.isValid { offsets["camera"] = (cameraTime - start).seconds }
    lastCamera = time
    if cameraOnly {
      lastVideo = time
      written += 1
    }
  }

  func append(_ sample: CMSampleBuffer, at time: CMTime) throws {
    guard writer.status == .writing else { throw failure }
    guard time >= start else { return }
    guard audio.isReadyForMoreMediaData else { dropped += 1; return }
    guard let desc = sample.formatDescription,
          let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee,
          asbd.mSampleRate > 0 else {
      throw MediaFailure("Invalid microphone audio format.")
    }
    let sampleRate = CMTimeScale(asbd.mSampleRate.rounded())
    let sampleCount = Int64(sample.numSamples)
    guard sampleCount > 0 else { return }

    // Anchor audio timestamps monotonically using exact PCM sample counts so
    // clock-drift estimation jitter on CMSyncConvertTime never stretches or
    // slows down audio near the end of a recording. Re-anchor only if there
    // is a genuine forward discontinuity (e.g., dropped buffer or mic stall).
    let pts: CMTime
    if !audioAnchorPTS.isValid || sampleRate != audioSampleRate {
      audioAnchorPTS = lastAudioEnd.isValid ? max(time, lastAudioEnd) : time
      audioSamplesWritten = 0
      audioSampleRate = sampleRate
      pts = audioAnchorPTS
    } else {
      let expected = audioAnchorPTS + CMTime(value: audioSamplesWritten, timescale: audioSampleRate)
      if abs((time - expected).seconds) > 0.05 && time > expected {
        audioAnchorPTS = time
        audioSamplesWritten = 0
        pts = audioAnchorPTS
      } else {
        pts = expected
      }
    }
    guard !lastAudio.isValid || pts > lastAudio else { return }

    var timing = CMSampleTimingInfo(
      duration: CMTime(value: 1, timescale: audioSampleRate),
      presentationTimeStamp: pts,
      decodeTimeStamp: .invalid
    )
    var copy: CMSampleBuffer?
    guard CMSampleBufferCreateCopyWithNewTiming(
      allocator: nil,
      sampleBuffer: sample,
      sampleTimingEntryCount: 1,
      sampleTimingArray: &timing,
      sampleBufferOut: &copy
    ) == noErr,
    let copy,
    audio.append(copy) else { throw failure }
    if !lastAudio.isValid { offsets["audio"] = (pts - start).seconds }
    lastAudio = pts
    audioSamplesWritten += sampleCount
    lastAudioEnd = audioAnchorPTS + CMTime(value: audioSamplesWritten, timescale: audioSampleRate)
  }

  func finish() async throws -> RecordingResult {
    guard writer.status == .writing else { throw failure }
    let lastVideoEnd = lastVideo.isValid ? (lastVideo + CMTime(value: 1, timescale: 30)) : .invalid
    let endTime: CMTime
    if lastVideoEnd.isValid && lastAudioEnd.isValid {
      endTime = max(lastVideoEnd, lastAudioEnd)
    } else if lastVideoEnd.isValid {
      endTime = lastVideoEnd
    } else {
      endTime = lastAudioEnd
    }
    if endTime.isValid && endTime > start {
      writer.endSession(atSourceTime: endTime)
    }
    video?.markAsFinished()
    camera?.markAsFinished()
    audio.markAsFinished()
    await writer.finishWriting()
    guard writer.status == .completed else { throw failure }
    let asset = AVURLAsset(url: writer.outputURL)
    let duration = try await asset.load(.duration)
    let expectedVideoCount = (cameraOnly || screenOnly) ? 1 : 2
    guard duration.isNumeric, duration.seconds > 0, try await asset.load(.isPlayable),
          try await asset.loadTracks(withMediaType: .video).count == expectedVideoCount,
          try await !asset.loadTracks(withMediaType: .audio).isEmpty else {
      if cameraOnly {
        throw MediaFailure("The movie needs camera and microphone audio. Check devices and record longer.")
      } else if screenOnly {
        throw MediaFailure("The movie needs screen and microphone audio. Check devices and record longer.")
      } else {
        throw MediaFailure("The movie needs both video and microphone audio. Check devices and record longer.")
      }
    }
    // Standalone recording creates & finalizes Media/sources.mov.
    // In-project recording writes directly to Media/Assets/<assetId>.mov and is
    // registered via ProjectBridge.finalizeRecordedAsset.
    if let projectID, targetAssetID == nil {
      _ = try await storage.finalize(projectID, offsets: offsets)
    }
    return RecordingResult(
      path: writer.outputURL.path,
      durationMs: Int64(duration.seconds * 1000),
      projectId: targetAssetID != nil ? projectID : nil,
      assetId: targetAssetID
    )
  }
}
