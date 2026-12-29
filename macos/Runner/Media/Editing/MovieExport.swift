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
    guard !composition.isEmpty, composition.duration > .zero else {
      throw MediaFailure("Add at least one clip to the timeline before exporting.")
    }
    guard [720, 1080, 1440, 2160].contains(options.height),
          (1...120).contains(options.fps),
          (1...200).contains(options.mbps) else {
      throw MediaFailure("Invalid export settings.")
    }
    let fm = FileManager.default
    let temp = try fm.url(
      for: .itemReplacementDirectory,
      in: .userDomainMask,
      appropriateFor: destination,
      create: true
    )
    defer { try? fm.removeItem(at: temp) }
    let url = temp.appendingPathComponent("render.mp4")
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let size = edit.layout.size(shortSide: Int(options.height))
    let encoding: [String: Any] = [
      AVVideoCodecKey: options.hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
      AVVideoWidthKey: Int(size.width),
      AVVideoHeightKey: Int(size.height),
      AVVideoColorPropertiesKey: [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
      ],
      AVVideoCompressionPropertiesKey: [
        AVVideoAverageBitRateKey: Int(options.mbps) * 1_000_000,
        AVVideoExpectedSourceFrameRateKey: Int(options.fps),
      ],
    ]
    guard writer.canApply(outputSettings: encoding, forMediaType: .video) else {
      throw MediaFailure("Unsupported codec or resolution. Try H.264 at 1080p.")
    }
    let video = AVAssetWriterInput(mediaType: .video, outputSettings: encoding)
    let allAudio = try await composition.asset.loadTracks(withMediaType: .audio)
    let includesAudio = !allAudio.isEmpty && options.omitAudio != true

    if composition.hasNoVideoTracks {
      // Placeholder-only timeline: render directly with MultiAssetFrameRenderer into an adaptor.
      let adaptor = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: video,
        sourcePixelBufferAttributes: [
          kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
          kCVPixelBufferWidthKey as String: Int(size.width),
          kCVPixelBufferHeightKey as String: Int(size.height),
        ]
      )
      guard writer.canAdd(video) else { throw MediaFailure("Incompatible video track.") }
      writer.add(video)

      var reader: AVAssetReader?
      var audioPair: (AVAssetReaderAudioMixOutput, AVAssetWriterInput)?
      let canonicalPCMSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: 48000,
        AVNumberOfChannelsKey: 2,
        AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false,
      ]
      if includesAudio {
        let r = try AVAssetReader(asset: composition.asset)
        let pcm = AVAssetReaderAudioMixOutput(audioTracks: allAudio, audioSettings: canonicalPCMSettings)
        pcm.audioMix = composition.mix(edit)
        let aac = AVAssetWriterInput(mediaType: .audio, outputSettings: [
          AVFormatIDKey: kAudioFormatMPEG4AAC,
          AVSampleRateKey: 48000,
          AVNumberOfChannelsKey: 2,
          AVEncoderBitRateKey: 192000,
        ])
        guard r.canAdd(pcm), writer.canAdd(aac) else { throw MediaFailure("Incompatible audio tracks.") }
        r.add(pcm)
        writer.add(aac)
        reader = r
        audioPair = (pcm, aac)
      }

      try check()
      if let reader, !reader.startReading() {
        throw reader.error ?? MediaFailure("Unable to start audio export.")
      }
      guard writer.startWriting() else {
        throw writer.error ?? MediaFailure("Unable to start export.")
      }
      writer.startSession(atSourceTime: .zero)

      let multiRenderer = MultiAssetFrameRenderer()
      let fps = max(1, Int(options.fps))
      let totalFrames = max(1, Int((composition.duration.seconds * Double(fps)).rounded()))
      var frameIndex = 0
      var audioFinished = audioPair == nil

      do {
        while frameIndex < totalFrames || !audioFinished {
          try check()
          guard writer.status == .writing, reader?.status != .failed else {
            throw writer.error ?? reader?.error ?? MediaFailure("Export interrupted. Check available disk space.")
          }
          var advanced = false
          if frameIndex < totalFrames && video.isReadyForMoreMediaData {
            advanced = true
            try autoreleasepool {
              let pts = CMTime(value: Int64(frameIndex), timescale: CMTimeScale(fps))
              let buffer = try multiRenderer.makePixelBuffer(size: size)
              let layers = composition.activeMultiLayers(at: pts)
              try multiRenderer.draw(edit.layout, layers: layers.map { ($0, nil) }, into: buffer)
              guard adaptor.append(buffer, withPresentationTime: pts) else {
                throw writer.error ?? MediaFailure("Encoding failed.")
              }
              frameIndex += 1
              let fraction = Double(frameIndex) / Double(totalFrames)
              state.withLock { $0.progress = min(0.99, max(0, fraction)) }
              if frameIndex >= totalFrames {
                video.markAsFinished()
              }
            }
          }
          if !audioFinished, let (pcm, aac) = audioPair, aac.isReadyForMoreMediaData {
            advanced = true
            try autoreleasepool {
              guard let sample = pcm.copyNextSampleBuffer() else {
                aac.markAsFinished()
                audioFinished = true
                return
              }
              guard aac.append(sample) else { throw writer.error ?? MediaFailure("Audio encoding failed.") }
            }
          }
          if !advanced { try await Task.sleep(for: .milliseconds(3)) }
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? MediaFailure("Could not finalize MP4.") }
      } catch {
        reader?.cancelReading()
        if writer.status == .writing { writer.cancelWriting() }
        throw error
      }
    } else {
      let reader = try AVAssetReader(asset: composition.asset)
      let render = composition.video(edit.layout, height: Int(options.height), fps: Int(options.fps))
      let source = AVAssetReaderVideoCompositionOutput(
        videoTracks: try await composition.asset.loadTracks(withMediaType: .video),
        videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
      )
      source.videoComposition = render
      let videoAdaptor: AVAssetWriterInputPixelBufferAdaptor? = composition.isMultiAsset
        ? AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: video,
            sourcePixelBufferAttributes: [
              kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
              kCVPixelBufferWidthKey as String: Int(size.width),
              kCVPixelBufferHeightKey as String: Int(size.height),
            ]
          )
        : nil
      var pairs: [(AVAssetReaderOutput, AVAssetWriterInput)] = [(source, video)]
      if includesAudio {
        let canonicalPCMSettings: [String: Any] = [
          AVFormatIDKey: kAudioFormatLinearPCM,
          AVSampleRateKey: 48000,
          AVNumberOfChannelsKey: 2,
          AVLinearPCMBitDepthKey: 16,
          AVLinearPCMIsFloatKey: false,
          AVLinearPCMIsBigEndianKey: false,
          AVLinearPCMIsNonInterleaved: false,
        ]
        let pcm = AVAssetReaderAudioMixOutput(audioTracks: allAudio, audioSettings: canonicalPCMSettings)
        pcm.audioMix = composition.mix(edit)
        let aac = AVAssetWriterInput(mediaType: .audio, outputSettings: [
          AVFormatIDKey: kAudioFormatMPEG4AAC,
          AVSampleRateKey: 48000,
          AVNumberOfChannelsKey: 2,
          AVEncoderBitRateKey: 192000,
        ])
        pairs.append((pcm, aac))
      }
      for (output, input) in pairs {
        guard reader.canAdd(output), writer.canAdd(input) else { throw MediaFailure("Incompatible media tracks.") }
        reader.add(output)
        writer.add(input)
      }
      try check()
      guard reader.startReading(), writer.startWriting() else {
        throw reader.error ?? writer.error ?? MediaFailure("Unable to start export.")
      }
      writer.startSession(atSourceTime: .zero)

      let fps = max(1, Int(options.fps))
      let frameDuration = CMTime(value: 1, timescale: CMTimeScale(fps))
      let halfFrame = CMTime(value: 1, timescale: CMTimeScale(fps * 2))
      let totalFrames = max(1, Int((composition.duration.seconds * Double(fps)).rounded()))
      let gapRenderer = composition.isMultiAsset ? MultiAssetFrameRenderer() : nil
      var nextFrameIndex = 0
      var pendingTailFill = false
      var heldFrame: CMSampleBuffer?

      do {
        while !pairs.isEmpty || pendingTailFill {
          try check()
          guard writer.status == .writing, reader.status != .failed else {
            throw writer.error ?? reader.error ?? MediaFailure("Export interrupted. Check available disk space.")
          }
          var advanced = false
          for i in pairs.indices.reversed() {
            let (output, input) = pairs[i]
            guard input.isReadyForMoreMediaData else { continue }
            advanced = true
            let held = input === video ? heldFrame : nil
            if held != nil { heldFrame = nil }
            let sample = held ?? autoreleasepool { output.copyNextSampleBuffer() }
            guard let sample else {
              if input === video, let videoAdaptor, nextFrameIndex < totalFrames {
                // Reader ended early (e.g. trailing gap or AI placeholder segment).
                // Keep `video` open and fill remaining frames via MultiAssetFrameRenderer.
                _ = videoAdaptor
                pendingTailFill = true
                pairs.remove(at: i)
                continue
              }
              input.markAsFinished()
              pairs.remove(at: i)
              continue
            }
            if input === video, let videoAdaptor, let gapRenderer {
              let pts = sample.presentationTimeStamp
              // Fill skipped gap/placeholder frames one per pass, holding the sample back.
              // `input` is checked before every append, which would otherwise raise an
              // exception Swift cannot catch, and audio keeps flowing during a long gap.
              let expected = CMTime(value: Int64(nextFrameIndex), timescale: CMTimeScale(fps))
              if nextFrameIndex < totalFrames, expected + halfFrame < pts {
                heldFrame = sample
                try autoreleasepool {
                  let filler = try gapRenderer.makePixelBuffer(size: size)
                  let layers = composition.activeMultiLayers(at: expected)
                  try gapRenderer.draw(edit.layout, layers: layers.map { ($0, nil) }, into: filler)
                  guard videoAdaptor.append(filler, withPresentationTime: expected) else {
                    throw writer.error ?? MediaFailure("Encoding failed.")
                  }
                  nextFrameIndex += 1
                }
                continue
              }
              try autoreleasepool {
                if let imageBuffer = CMSampleBufferGetImageBuffer(sample) {
                  let quantizedPts = CMTime(value: Int64(nextFrameIndex), timescale: CMTimeScale(fps))
                  let appendPts = abs(pts.seconds - quantizedPts.seconds) <= halfFrame.seconds ? quantizedPts : pts
                  guard videoAdaptor.append(imageBuffer, withPresentationTime: appendPts) else {
                    throw writer.error ?? MediaFailure("Encoding failed.")
                  }
                  let frameAtPts = Int((appendPts.seconds * Double(fps)).rounded()) + 1
                  nextFrameIndex = max(nextFrameIndex + 1, frameAtPts)
                } else {
                  guard input.append(sample) else { throw writer.error ?? MediaFailure("Encoding failed.") }
                }
              }
              let fraction = Double(nextFrameIndex) / Double(totalFrames)
              state.withLock { $0.progress = min(0.99, max(0, fraction)) }
            } else {
              try autoreleasepool {
                guard input.append(sample) else { throw writer.error ?? MediaFailure("Encoding failed.") }
                if input === video {
                  let fraction = sample.presentationTimeStamp.seconds / composition.duration.seconds
                  state.withLock { $0.progress = min(0.99, max(0, fraction)) }
                }
              }
            }
          }
          if pendingTailFill, let videoAdaptor, let gapRenderer, video.isReadyForMoreMediaData {
            advanced = true
            try autoreleasepool {
              if nextFrameIndex < totalFrames {
                let pts = CMTime(value: Int64(nextFrameIndex), timescale: CMTimeScale(fps))
                let filler = try gapRenderer.makePixelBuffer(size: size)
                let layers = composition.activeMultiLayers(at: pts)
                try gapRenderer.draw(edit.layout, layers: layers.map { ($0, nil) }, into: filler)
                guard videoAdaptor.append(filler, withPresentationTime: pts) else {
                  throw writer.error ?? MediaFailure("Encoding failed.")
                }
                nextFrameIndex += 1
                let fraction = Double(nextFrameIndex) / Double(totalFrames)
                state.withLock { $0.progress = min(0.99, max(0, fraction)) }
              }
              if nextFrameIndex >= totalFrames {
                video.markAsFinished()
                pendingTailFill = false
              }
            }
          }
          _ = frameDuration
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
    }

    let movie = AVURLAsset(url: url)
    let codec = options.hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264
    guard try await movie.load(.isPlayable),
          let track = try await movie.loadTracks(withMediaType: .video).first,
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
      _ = try fm.replaceItemAt(destination, withItemAt: url)
    } else {
      try fm.moveItem(at: url, to: destination)
    }
    state.withLock { $0.progress = 1 }
  }
}
