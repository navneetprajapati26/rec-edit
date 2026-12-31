import AVFoundation
import FlutterMacOS
import UniformTypeIdentifiers

// Separate generators keep inspection independent from the playback clock.
actor FrameSampler {
  private let cache = NSCache<NSString, NSData>()
  private var identity = ""
  init() { cache.totalCostLimit = 16 * 1024 * 1024; cache.countLimit = 40 }

  static func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
    guard a.count == b.count, !a.isEmpty else { return 0 }
    var total = 0
    for i in a.indices { total += abs(Int(a[i]) - Int(b[i])) }
    return Double(total) / (255 * Double(a.count))
  }

  static func metadata(_ url: URL, loudness: (result: Double, source: Double)? = nil) async throws -> String {
    let asset = AVURLAsset(url: url)
    guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw MediaFailure("Video missing.") }
    let size = try await track.load(.naturalSize)
    var info: [String: Any] = [
      "width": Int(size.width),
      "height": Int(size.height),
      "durationMs": Int(try await asset.load(.duration).seconds * 1000),
      "bytes": try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0,
    ]
    if let loudness {
      info["loudnessLufs"] = (loudness.result * 10).rounded() / 10
      info["sourceLoudnessLufs"] = (loudness.source * 10).rounded() / 10
    }
    return String(decoding: try JSONSerialization.data(withJSONObject: info), as: UTF8.self)
  }

  func sample(
    _ project: MovieProject,
    url: URL,
    editJson: String,
    source: String,
    times: [Int64],
    width: Int64,
    height: Int64,
    png: Bool,
    quality: Double,
    measure: Bool
  ) async throws -> [FrameSample] {
    guard (1...(measure ? 240 : 24)).contains(times.count),
          (32...3840).contains(width),
          (32...3840).contains(height),
          (0...1).contains(quality) else { throw MediaFailure("Invalid sample limits.") }
    let payload = try EditPayload.decode(editJson)
    var draft = project
    if payload.clips == nil {
      draft.setEditWithoutClips(payload.edit)
    } else {
      draft.edit = payload.edit
    }
    if let assets = payload.assets { draft.assets = assets }
    if let clips = payload.clips { draft.clips = clips }
    if let tracks = payload.tracks { draft.tracks = tracks }
    if let groups = payload.groups { draft.groups = groups }
    try draft.edit.validate(draft.duration, allowEmptyRanges: draft.allowsEmptyRanges)

    let folder = draft.media.isEmpty
      ? url
      : url.deletingLastPathComponent().deletingLastPathComponent()

    let modified = draft.media.isEmpty
      ? nil
      : (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
    let current = "\(draft.id)|\(String(describing: modified))|\(editJson)"
    if current != identity { cache.removeAllObjects(); identity = current }

    var staticComposition: EditComposition?
    var generator: AVAssetImageGenerator?
    var firstSample = CMTime.zero
    let multiRenderer = MultiAssetFrameRenderer()

    if source == "composite" {
      let composition = try await EditComposition.make(
        draft,
        url,
        projectFolder: folder,
        preferClips: payload.clips != nil
      )
      if composition.hasNoVideoTracks {
        staticComposition = composition
      } else {
        let gen = AVAssetImageGenerator(asset: composition.asset)
        let layout = draft.edit.layout
        let scale = min(Double(width) / layout.width, Double(height) / layout.height)
        let side = max(2, Int(min(layout.width, layout.height) * scale))
        gen.videoComposition = composition.video(
          layout,
          height: side,
          fps: max(1, Int(max(1, draft.fps).rounded()))
        )
        generator = gen
      }
    } else {
      guard !draft.media.isEmpty else {
        throw MediaFailure("Raw \(source) track is unavailable on multi-clip projects without a primary recording. Use source=\"composite\".")
      }
      let asset = AVURLAsset(url: url)
      let role = source == "webcam" ? "camera" : "screen"
      if role == "screen" && draft.isCameraOnly {
        throw MediaFailure("Screen track unavailable in camera-only project.")
      }
      guard let input = try await asset.loadTracks(withMediaType: .video).first(where: { $0.trackID == draft.trackIDs[role] }) else {
        throw MediaFailure("Requested track unavailable.")
      }
      let single = AVMutableComposition()
      guard let output = single.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
        throw MediaFailure("Track unavailable.")
      }
      let available = try await input.load(.timeRange)
      firstSample = available.start
      try output.insertTimeRange(available, of: input, at: available.start)
      output.preferredTransform = try await input.load(.preferredTransform)
      let gen = AVAssetImageGenerator(asset: single)
      gen.appliesPreferredTrackTransform = true
      generator = gen
    }

    if let generator {
      generator.maximumSize = CGSize(width: Int(width), height: Int(height))
      let tick = CMTime(seconds: 1 / max(1, draft.fps), preferredTimescale: 60000)
      generator.requestedTimeToleranceBefore = tick
      generator.requestedTimeToleranceAfter = .zero
    }
    defer { generator?.cancelAllCGImageGeneration() }

    var result: [FrameSample] = []
    var previous: [UInt8] = []
    var budget = 24 * 1024 * 1024
    let layout = draft.edit.layout
    let fitScale = min(Double(width) / layout.width, Double(height) / layout.height)
    let staticSize = CGSize(
      width: max(2, (layout.width * fitScale).rounded()),
      height: max(2, (layout.height * fitScale).rounded())
    )

    for ms in times {
      try Task.checkCancellation()
      let requested = CMTime(value: ms, timescale: 1000)
      let key = "\(source)-\(ms)-\(width)-\(height)-\(png)-\(quality)" as NSString
      if !measure, identity == current, let bytes = cache.object(forKey: key) as Data?,
         let decoded = try? JSONDecoder().decode(CachedFrame.self, from: bytes) {
        budget -= decoded.data.count
        guard budget >= 0 else { throw MediaFailure("Reduce frame count or dimensions.") }
        result.append(decoded.sample(0))
        continue
      }

      let image: CGImage
      let actual: CMTime
      if let staticComposition {
        let clampedTime = max(.zero, min(staticComposition.duration, requested))
        let layers = staticComposition.activeMultiLayers(at: clampedTime)
        image = try multiRenderer.renderCGImage(layout, layers: layers, size: staticSize)
        actual = clampedTime
      } else if let generator {
        let pair = try await generator.image(at: max(firstSample, requested))
        image = pair.image
        actual = pair.actualTime
      } else {
        throw MediaFailure("Unable to initialize frame sampler.")
      }

      try autoreleasepool {
        var delta = 0.0
        var data = Data()
        if measure {
          var pixels = [UInt8](repeating: 0, count: 160 * 90)
          try pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(
              data: bytes.baseAddress,
              width: 160,
              height: 90,
              bitsPerComponent: 8,
              bytesPerRow: 160,
              space: CGColorSpaceCreateDeviceGray(),
              bitmapInfo: 0
            ) else { throw MediaFailure("Sample unavailable.") }
            context.draw(image, in: CGRect(x: 0, y: 0, width: 160, height: 90))
          }
          delta = Self.difference(previous, pixels)
          previous = pixels
        } else {
          let output = NSMutableData()
          guard let sink = CGImageDestinationCreateWithData(
            output,
            (png ? UTType.png : UTType.jpeg).identifier as CFString,
            1,
            nil
          ) else { throw MediaFailure("Image encoding unavailable.") }
          CGImageDestinationAddImage(sink, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
          guard CGImageDestinationFinalize(sink) else { throw MediaFailure("Image encoding failed.") }
          data = output as Data
          budget -= data.count
          guard budget >= 0 else { throw MediaFailure("Reduce frame count or dimensions.") }
        }
        let item = CachedFrame(
          data: data,
          time: Int64((actual.seconds * 1000).rounded()),
          width: image.width,
          height: image.height
        )
        if !measure, current == identity, let encoded = try? JSONEncoder().encode(item) {
          cache.setObject(encoded as NSData, forKey: key, cost: encoded.count)
        }
        result.append(item.sample(delta))
      }
    }
    return result
  }

  private struct CachedFrame: Codable {
    let data: Data
    let time: Int64
    let width, height: Int
    func sample(_ delta: Double) -> FrameSample {
      FrameSample(
        image: FlutterStandardTypedData(bytes: data),
        actualMs: time,
        width: Int64(width),
        height: Int64(height),
        change: delta
      )
    }
  }
}
