import AVFoundation
import CoreImage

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

  init(
    _ sources: [SourceLayer],
    _ layout: CanvasLayout,
    _ timeRange: CMTimeRange,
    activeVisualTrackID: CMPersistentTrackID? = nil,
    visualFitMode: String? = nil,
    cameraOnlyNoVisual: Bool = false,
    isCameraOnly: Bool = false
  ) {
    self.sources = sources
    self.layout = layout
    self.timeRange = timeRange
    self.activeVisualTrackID = activeVisualTrackID
    self.visualFitMode = visualFitMode
    self.cameraOnlyNoVisual = cameraOnlyNoVisual
    self.isCameraOnly = isCameraOnly
    requiredSourceTrackIDs = sources.map { NSNumber(value: $0.id) }
  }

  convenience init(_ sources: [SourceLayer], _ layout: CanvasLayout, _ duration: CMTime) {
    self.init(sources, layout, CMTimeRange(start: .zero, duration: duration))
  }
}

final class EditorCompositor: NSObject, AVVideoCompositing {
  private let queue = DispatchQueue(label: "FrameCast.edit.render", qos: .userInitiated)
  private let renderer = LayerRenderer()
  var sourcePixelBufferAttributes: [String: any Sendable]? {
    [kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_32BGRA,
       kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]]
  }
  var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
    [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
     kCVPixelBufferMetalCompatibilityKey as String: true]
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
        } catch { request.finish(with: error) }
      }
    }
  }
}

struct EditComposition {
  let asset: AVMutableComposition
  let sources: [SourceLayer]
  let audio: AVCompositionTrack?
  let extraAudio: [(track: AVCompositionTrack, volume: Float)]
  let duration: CMTime
  let visualSegments: [VisualSegmentSpec]
  let isCameraOnly: Bool

  static func make(_ project: MovieProject, _ url: URL, projectFolder: URL? = nil) async throws -> Self {
    let edit = project.edit
    try edit.validate(project.duration)
    let folder = projectFolder ?? url.deletingLastPathComponent().deletingLastPathComponent()
    let original = AVURLAsset(url: url)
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
      return CMTimeRange(start: CMTime(value: pair[0], timescale: 1000),
                         end: CMTime(value: pair[1], timescale: 1000))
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
            let track = composition.addMutableTrack(withMediaType: source.mediaType,
                                                    preferredTrackID: kCMPersistentTrackID_Invalid) else {
        throw MediaFailure("The \(role) track is missing or damaged.")
      }
      let available = try await source.load(.timeRange)
      var cursor = CMTime.zero
      for span in spans {
        let intersection = CMTimeRangeGetIntersection(span,otherRange: available)
        if !intersection.isEmpty && intersection.isValid {
          try track.insertTimeRange(intersection, of: source, at: cursor + (intersection.start - span.start))
        }
        cursor = cursor + span.duration
      }
      if isAudio { audio = track }
      else { sources.append(SourceLayer(role: role, id: track.trackID, transform: try await source.load(.preferredTransform))) }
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
        let clipAsset = AVURLAsset(url: clipURL)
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
          : CMTimeRange(start: CMTime(value: clip.timelineStartMs, timescale: 1000),
                        end: CMTime(value: clip.timelineEndMs, timescale: 1000))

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
        guard let vTrack = composition.addMutableTrack(withMediaType: .video,
                                                       preferredTrackID: kCMPersistentTrackID_Invalid) else {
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
                guard let aTrack = composition.addMutableTrack(withMediaType: .audio,
                                                               preferredTrackID: kCMPersistentTrackID_Invalid) else {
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
      composition.insertEmptyTimeRange(CMTimeRange(start: composition.duration,end: duration))
    }
    return Self(
      asset: composition,
      sources: sources,
      audio: audio,
      extraAudio: extraAudio,
      duration: duration,
      visualSegments: visualSegments,
      isCameraOnly: project.isCameraOnly
    )
  }

  func video(_ layout: CanvasLayout, height: Int, fps: Int = 30) -> AVVideoComposition {
    let video = AVMutableVideoComposition()
    video.customVideoCompositorClass = EditorCompositor.self
    video.renderSize = layout.size(shortSide: height)
    video.frameDuration = CMTime(value: 1,timescale: CMTimeScale(fps))
    if visualSegments.isEmpty {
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
