import AVFoundation
import CoreImage

struct SourceLayer {
  let id: CMPersistentTrackID
  let transform: CGAffineTransform
}

final class FrameInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
  let timeRange: CMTimeRange
  let enablePostProcessing = false
  let containsTweening = false
  let passthroughTrackID = kCMPersistentTrackID_Invalid
  let requiredSourceTrackIDs: [NSValue]?
  let sources: [SourceLayer]
  let layout: CanvasLayout

  init(_ sources: [SourceLayer], _ layout: CanvasLayout, _ duration: CMTime) {
    self.sources = sources
    self.layout = layout
    timeRange = CMTimeRange(start: .zero,duration: duration)
    requiredSourceTrackIDs = sources.map { NSNumber(value: $0.id) }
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
        func image(_ index: Int) -> CIImage? {
          guard spec.sources.indices.contains(index) else { return nil }
          let source = spec.sources[index]
          guard let buffer = request.sourceFrame(byTrackID: source.id) else { return nil }
          return CIImage(cvPixelBuffer: buffer).transformed(by: source.transform)
        }
        do {
          try self.renderer.draw(spec.layout, screen: image(0), camera: image(1), into: target)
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
  let duration: CMTime

  static func make(_ project: MovieProject, _ url: URL) async throws -> Self {
    let edit = project.edit
    try edit.validate(project.duration)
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
    let roles = (project.flattened ? ["screen"] : ["screen","camera"]) + (project.channels > 0 ? ["audio"] : [])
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
      else { sources.append(SourceLayer(id: track.trackID,transform: try await source.load(.preferredTransform))) }
    }
    guard composition.duration > .zero else { throw MediaFailure("No media in this selection.") }
    if composition.duration < duration {
      composition.insertEmptyTimeRange(CMTimeRange(start: composition.duration,end: duration))
    }
    return Self(asset: composition,sources: sources,audio: audio,duration: duration)
  }

  func video(_ layout: CanvasLayout, height: Int, fps: Int = 30) -> AVVideoComposition {
    let video = AVMutableVideoComposition()
    video.customVideoCompositorClass = EditorCompositor.self
    video.renderSize = layout.size(shortSide: height)
    video.frameDuration = CMTime(value: 1,timescale: CMTimeScale(fps))
    video.instructions = [FrameInstruction(sources,layout,duration)]
    video.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
    video.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
    video.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
    return video
  }

  func mix(_ edit: EditState) -> AVAudioMix? {
    guard let audio else { return nil }
    let mix = AVMutableAudioMix()
    let params = AVMutableAudioMixInputParameters(track: audio)
    params.setVolume(edit.muted ? 0 : Float(edit.volume), at: .zero)
    mix.inputParameters = [params]
    return mix
  }
}
