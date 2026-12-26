import AVFoundation
import os

final class MovieExport: @unchecked Sendable {
  private let state = OSAllocatedUnfairLock(initialState: (progress: 0.0, cancelled: false))
  var progress: Double { state.withLock { $0.progress } }
  func cancel() { state.withLock { $0.cancelled = true } }

  private func check() throws {
    if state.withLock({ $0.cancelled }) { throw CancellationError() }
  }

  func write(_ composition: EditComposition, edit: EditState, options: ExportOptions, to destination: URL) async throws {
    guard [720,1080,1440,2160].contains(options.height), (1...120).contains(options.fps),
          (1...200).contains(options.mbps) else { throw MediaFailure("Invalid export settings.") }
    let fm = FileManager.default
    let temp = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                          appropriateFor: destination, create: true)
    defer { try? fm.removeItem(at: temp) }
    let url = temp.appendingPathComponent("render.mp4")
    let reader = try AVAssetReader(asset: composition.asset)
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let render = composition.video(edit.layout, height: Int(options.height), fps: Int(options.fps))
    let size = render.renderSize
    let source = AVAssetReaderVideoCompositionOutput(videoTracks: try await composition.asset.loadTracks(withMediaType: .video),
      videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    source.videoComposition = render
    let encoding: [String: Any] = [
      AVVideoCodecKey: options.hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
      AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
      AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
      AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Int(options.mbps)*1_000_000,
        AVVideoExpectedSourceFrameRateKey: Int(options.fps)]]
    guard writer.canApply(outputSettings: encoding,forMediaType: .video) else {
      throw MediaFailure("Unsupported codec or resolution. Try H.264 at 1080p.")
    }
    let video = AVAssetWriterInput(mediaType: .video,outputSettings: encoding)
    var pairs: [(AVAssetReaderOutput, AVAssetWriterInput)] = [(source,video)]
    let allAudio = try await composition.asset.loadTracks(withMediaType: .audio)
    let includesAudio = !allAudio.isEmpty && options.omitAudio != true
    if includesAudio {
      let pcm = AVAssetReaderAudioMixOutput(audioTracks: allAudio, audioSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
      pcm.audioMix = composition.mix(edit)
      let aac = AVAssetWriterInput(mediaType: .audio, outputSettings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC,AVSampleRateKey: 48000,AVNumberOfChannelsKey: 2,AVEncoderBitRateKey: 192000])
      pairs.append((pcm,aac))
    }
    for (output,input) in pairs {
      guard reader.canAdd(output), writer.canAdd(input) else { throw MediaFailure("Incompatible media tracks.") }
      reader.add(output)
      writer.add(input)
    }
    try check()
    guard reader.startReading(), writer.startWriting() else {
      throw reader.error ?? writer.error ?? MediaFailure("Unable to start export.")
    }
    writer.startSession(atSourceTime: .zero)
    do {
      while !pairs.isEmpty {
        try check()
        guard writer.status == .writing, reader.status != .failed else {
          throw writer.error ?? reader.error ?? MediaFailure("Export interrupted. Check available disk space.")
        }
        var advanced = false
        for i in pairs.indices.reversed() {
          let (output,input) = pairs[i]
          guard input.isReadyForMoreMediaData else { continue }
          advanced = true
          try autoreleasepool {
            guard let sample = output.copyNextSampleBuffer() else {
              input.markAsFinished()
              pairs.remove(at: i)
              return
            }
            guard input.append(sample) else { throw writer.error ?? MediaFailure("Encoding failed.") }
            if input === video {
              let fraction = sample.presentationTimeStamp.seconds/composition.duration.seconds
              state.withLock { $0.progress = min(0.99,max(0,fraction)) }
            }
          }
        }
        if !advanced { try await Task.sleep(for: .milliseconds(3)) }
      }
      guard reader.status == .completed else { throw reader.error ?? MediaFailure("Incomplete render.") }
      await writer.finishWriting()
      guard writer.status == .completed else { throw writer.error ?? MediaFailure("Could not finalize MP4.") }
    } catch {
      reader.cancelReading()
      if writer.status == .writing { writer.cancelWriting() }
      throw error
    }
    let movie = AVURLAsset(url: url)
    let codec = options.hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264
    guard try await movie.load(.isPlayable), let track = try await movie.loadTracks(withMediaType: .video).first,
          try await track.load(.naturalSize) == size,
          let description = try await track.load(.formatDescriptions).first,
          CMFormatDescriptionGetMediaSubType(description) == codec,
          abs(try await movie.load(.duration).seconds - composition.duration.seconds) < 0.15 else {
      throw MediaFailure("Export validation failed. Check output format and duration.")
    }
    if includesAudio {
      guard let track = try await movie.loadTracks(withMediaType: .audio).first,
            let format = try await track.load(.formatDescriptions).first,
            CMFormatDescriptionGetMediaSubType(format) == kAudioFormatMPEG4AAC else {
        throw MediaFailure("Missing AAC audio.")
      }
    }
    try check()
    if fm.fileExists(atPath: destination.path) {
      _ = try fm.replaceItemAt(destination,withItemAt: url)
    } else { try fm.moveItem(at: url,to: destination) }
    state.withLock { $0.progress = 1 }
  }
}
