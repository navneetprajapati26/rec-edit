import AVFoundation
import ImageIO
import UniformTypeIdentifiers

actor MediaCache {
  private let storage: ProjectStorageService
  init(storage: ProjectStorageService = .shared) { self.storage = storage }
  private var generation = -1
  private var active: [UUID: AVAssetImageGenerator] = [:]
  private var waiting: [CheckedContinuation<Void,Never>] = []
  private var running = 0
  private var waveformReader: AVAssetReader?

  func cancel(_ next: Int = -1) {
    generation = next
    for generator in active.values { generator.cancelAllCGImageGeneration() }
    waveformReader?.cancelReading()
  }

  func thumbnail(_ id: String, time: Int64, token: Int, timeline: EditComposition?,
                 project: MovieProject?) async throws -> String {
    if time >= 0 {
      guard token >= generation else { throw CancellationError() }
      if generation != token {
        generation = token
        for generator in active.values { generator.cancelAllCGImageGeneration() }
      }
    }
    if running >= 2 { await withCheckedContinuation { waiting.append($0) } }
    else { running += 1 }
    defer {
      if waiting.isEmpty { running -= 1 } else { waiting.removeFirst().resume() }
    }
    guard time < 0 || generation == token else { throw CancellationError() }
    let store = storage
    let folder = try await store.location(id)
    let path = time < 0 ? "thumbnail.jpg" : "Cache/\(token)-\(time).jpg"
    let url = folder.appendingPathComponent(path)
    if FileManager.default.fileExists(atPath: url.path) { return url.path }
    let edit: EditComposition
    let layout: CanvasLayout
    if time >= 0, let timeline, let project, project.id == id {
      edit = timeline
      layout = project.edit.layout
    } else {
      let (saved, media) = try await store.load(id)
      let savedFolder = saved.media.isEmpty ? media : media.deletingLastPathComponent().deletingLastPathComponent()
      edit = try await EditComposition.make(saved, media, projectFolder: savedFolder)
      layout = saved.edit.layout
    }
    if edit.hasNoVideoTracks {
      let fm = FileManager.default
      let parent = url.deletingLastPathComponent()
      if time >= 0 {
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
      }
      let height = time < 0 ? 270 : 90
      let size = layout.size(shortSide: height)
      let ms = time < 0 ? 0 : time
      let layers = edit.activeMultiLayers(at: CMTime(value: ms, timescale: 1000))
      let image = try MultiAssetFrameRenderer().renderCGImage(layout, layers: layers, size: size)
      let data = NSMutableData()
      guard let sink = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
      else { throw MediaFailure("Thumbnail unavailable.") }
      CGImageDestinationAddImage(sink, image, nil)
      guard CGImageDestinationFinalize(sink) else { throw MediaFailure("Thumbnail write failed.") }
      try (data as Data).write(to: url, options: .atomic)
      return url.path
    }
    let key = UUID()
    let generator = AVAssetImageGenerator(asset: edit.asset)
    generator.videoComposition = edit.video(layout,height: time < 0 ? 270 : 90)
    generator.requestedTimeToleranceAfter = CMTime(value: 1,timescale: 5)
    generator.requestedTimeToleranceBefore = .zero
    active[key] = generator
    defer { active[key] = nil }
    let ms = time < 0 ? min(500,Int64(edit.duration.seconds*200)) : time
    let image = try await generator.image(at: CMTime(value: ms,timescale: 1000)).image
    guard time < 0 || generation == token else { throw CancellationError() }
    let fm = FileManager.default
    let parent = url.deletingLastPathComponent()
    if time >= 0 {
      try fm.createDirectory(at: parent,withIntermediateDirectories: true)
      let old = try fm.contentsOfDirectory(at: parent,includingPropertiesForKeys: nil).filter { $0.pathExtension == "jpg" }
      if old.count >= 160 {
        // Evict old generations first, then the oldest tiles even during a single long edit.
        let ordered = old.map { file in
          (file, file.lastPathComponent.hasPrefix("\(token)-"),
           (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
        }.sorted { a, b in a.1 == b.1 ? a.2 < b.2 : !a.1 }
        for entry in ordered.prefix(old.count - 159) { try? fm.removeItem(at: entry.0) }
      }
    }
    let data = NSMutableData()
    guard let sink = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
    else { throw MediaFailure("Thumbnail unavailable.") }
    CGImageDestinationAddImage(sink,image,nil)
    guard CGImageDestinationFinalize(sink) else { throw MediaFailure("Thumbnail write failed.") }
    try (data as Data).write(to: url,options: .atomic)
    return url.path
  }

  func assetThumbnail(projectId: String, assetId: String, timeMs: Int64) async throws -> String? {
    let folder = try await storage.location(projectId)
    let project = try ProjectStorageService.read(folder)
    guard let asset = project.assets.first(where: { $0.id.lowercased() == assetId.lowercased() }) else {
      throw MediaFailure("Asset not found.")
    }
    if asset.kind == "ai_placeholder" || asset.kind == "audio" {
      return nil
    }
    guard let relative = asset.relativeMediaPath else {
      return nil
    }
    let cacheDir = folder.appendingPathComponent("Cache")
    let fm = FileManager.default
    try fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)
    let fileName = timeMs <= 0 ? "asset_\(asset.id).jpg" : "asset_\(asset.id)_\(timeMs).jpg"
    let thumbURL = cacheDir.appendingPathComponent(fileName)
    if fm.fileExists(atPath: thumbURL.path) {
      return thumbURL.path
    }
    let fileURL = try await storage.validateMediaAssetPath(relative: relative, in: folder)
    if asset.kind == "image" && timeMs < 0 {
      return fileURL.path
    }
    let cgImage: CGImage
    if asset.kind == "image" {
      let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: 320,
      ]
      guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil),
            let img = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
        throw MediaFailure("Unable to decode image thumbnail.")
      }
      cgImage = img
    } else {
      let avAsset = await EditAssetCache.shared.asset(for: fileURL)
      let generator = AVAssetImageGenerator(asset: avAsset)
      generator.appliesPreferredTrackTransform = true
      generator.maximumSize = CGSize(width: 320, height: 180)
      generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 5)
      generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 5)
      defer { generator.cancelAllCGImageGeneration() }
      let requestedMs = timeMs > 0 ? min(timeMs, max(0, asset.mediaDurationMs - 1)) : min(250, max(0, asset.mediaDurationMs / 4))
      cgImage = try await generator.image(at: CMTime(value: requestedMs, timescale: 1000)).image
    }
    let data = NSMutableData()
    guard let sink = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
      throw MediaFailure("Asset thumbnail encoding unavailable.")
    }
    CGImageDestinationAddImage(sink, cgImage, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
    guard CGImageDestinationFinalize(sink) else {
      throw MediaFailure("Asset thumbnail write failed.")
    }
    try (data as Data).write(to: thumbURL, options: .atomic)
    return thumbURL.path
  }

  private func readAudioPeaks(
    url: URL,
    durationMs: Int64,
    cacheURL: URL,
    trackCancellation: Bool = false
  ) async throws -> [Double] {
    if durationMs <= 0 { return [] }
    if let data = try? Data(contentsOf: cacheURL),
       let saved = try? JSONDecoder().decode([Double].self, from: data) {
      return saved
    }
    let asset = await EditAssetCache.shared.asset(for: url)
    guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return [] }
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
      AVFormatIDKey: kAudioFormatLinearPCM,
      AVLinearPCMBitDepthKey: 16,
      AVLinearPCMIsFloatKey: false,
      AVLinearPCMIsNonInterleaved: false,
    ])
    guard reader.canAdd(output) else { return [] }
    reader.add(output)
    if trackCancellation { waveformReader = reader }
    guard reader.startReading() else { return [] }
    defer {
      if trackCancellation, waveformReader === reader { waveformReader = nil }
    }
    var peaks = [Double](repeating: 0, count: min(16000, max(1, Int(durationMs / 30) + 1)))
    var count = 0
    while let sample = output.copyNextSampleBuffer() {
      if let data = try sample.dataBuffer?.dataBytes() {
        // One buffer can be longer than a peak, mostly in uncompressed files.
        let perSecond = 1000 * Double(peaks.count) / Double(durationMs)
        let first = sample.presentationTimeStamp.seconds * perSecond
        let length = sample.duration.seconds * perSecond
        data.withUnsafeBytes { bytes in
          let values = bytes.bindMemory(to: Int16.self)
          for i in stride(from: 0, to: values.count, by: 7) {
            let position = first + length * Double(i) / Double(values.count)
            guard position >= 0, position < Double(peaks.count) else { continue }
            peaks[Int(position)] = max(peaks[Int(position)], abs(Double(values[i])) / 32768)
          }
        }
      }
      count += 1
      if count % 32 == 0 { await Task.yield() }
    }
    guard reader.status == .completed else { return [] }
    let parent = cacheURL.deletingLastPathComponent()
    try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    try? JSONEncoder().encode(peaks).write(to: cacheURL, options: .atomic)
    return peaks
  }

  func assetWaveform(projectId: String, assetId: String) async throws -> [Double] {
    let folder = try await storage.location(projectId)
    let project = try ProjectStorageService.read(folder)
    guard let asset = project.assets.first(where: { $0.id.lowercased() == assetId.lowercased() }) else {
      throw MediaFailure("Asset not found.")
    }
    if asset.kind == "ai_placeholder" || asset.kind == "image" { return [] }
    guard let relative = asset.relativeMediaPath else { return [] }
    let fileURL = try await storage.validateMediaAssetPath(relative: relative, in: folder)
    var durationMs = asset.mediaDurationMs
    if durationMs <= 0 {
      let avAsset = await EditAssetCache.shared.asset(for: fileURL)
      if let track = try await avAsset.loadTracks(withMediaType: .audio).first {
        let dur = try await track.load(.timeRange).duration.seconds
        if dur.isFinite && dur > 0 { durationMs = Int64((dur * 1000).rounded()) }
      }
    }
    let cacheURL = folder.appendingPathComponent("Cache/asset_peaks_\(asset.id).json")
    return try await readAudioPeaks(url: fileURL, durationMs: durationMs, cacheURL: cacheURL)
  }

  func waveform(_ id: String) async throws -> [Double] {
    let folder = try await storage.location(id)
    let (project, url) = try await storage.load(id)
    if project.media.isEmpty || EditComposition.usesMultiAssetTimeline(project) {
      let timelineDurationMs = project.computedTimelineDurationMs
      guard timelineDurationMs > 0 else { return [] }
      let count = min(16000, max(1, Int(timelineDurationMs / 30) + 1))
      var combined = [Double](repeating: 0, count: count)
      let assetsById = Dictionary(uniqueKeysWithValues: project.assets.map { ($0.id.lowercased(), $0) })
      var assetPeaksCache: [String: (durationMs: Int64, peaks: [Double])] = [:]
      var hadAnyAudio = false

      for clip in TrackRules.audibleClips(project.tracks, project.clips) {
        guard let asset = assetsById[clip.assetId.lowercased()],
              asset.kind != "ai_placeholder",
              asset.kind != "image",
              let relative = asset.relativeMediaPath else { continue }
        let assetKey = asset.id.lowercased()
        let entry: (durationMs: Int64, peaks: [Double])
        if let cached = assetPeaksCache[assetKey] {
          entry = cached
        } else {
          guard let fileURL = try? await storage.validateMediaAssetPath(relative: relative, in: folder) else {
            continue
          }
          var durMs = asset.mediaDurationMs
          if durMs <= 0 {
            let avAsset = await EditAssetCache.shared.asset(for: fileURL)
            if let track = try await avAsset.loadTracks(withMediaType: .audio).first {
              let dur = try await track.load(.timeRange).duration.seconds
              if dur.isFinite && dur > 0 { durMs = Int64((dur * 1000).rounded()) }
            }
          }
          let cacheURL = folder.appendingPathComponent("Cache/asset_peaks_\(asset.id).json")
          let peaks = (try? await readAudioPeaks(url: fileURL, durationMs: durMs, cacheURL: cacheURL)) ?? []
          entry = (durMs, peaks)
          assetPeaksCache[assetKey] = entry
        }
        guard entry.durationMs > 0, !entry.peaks.isEmpty else { continue }
        hadAnyAudio = true
        let clipStartMs = max(Int64(0), clip.timelineStartMs)
        let clipEndMs = min(timelineDurationMs, clip.timelineEndMs)
        guard clipEndMs > clipStartMs else { continue }
        let sourceStartMs = max(Int64(0), clip.sourceStartMs)
        let sourceEndMs = min(entry.durationMs, clip.sourceEndMs)
        let clipDur = Double(clipEndMs - clipStartMs)
        let srcDur = Double(max(Int64(1), sourceEndMs - sourceStartMs))
        let gain = max(0, min(2.0, clip.volume))

        let dstStartIdx = max(0, min(count - 1, Int(Double(clipStartMs) * Double(count) / Double(timelineDurationMs))))
        let dstEndIdx = max(dstStartIdx, min(count - 1, Int(Double(clipEndMs) * Double(count) / Double(timelineDurationMs))))
        let srcCount = entry.peaks.count
        for dstIdx in dstStartIdx...dstEndIdx {
          let dstMs = (Double(dstIdx) + 0.5) * Double(timelineDurationMs) / Double(count)
          let frac = max(0, min(1, (dstMs - Double(clipStartMs)) / clipDur))
          let srcMs = Double(sourceStartMs) + frac * srcDur
          let srcIdx = max(0, min(srcCount - 1, Int(srcMs * Double(srcCount) / Double(entry.durationMs))))
          combined[dstIdx] = max(combined[dstIdx], min(1.0, entry.peaks[srcIdx] * gain))
        }
      }
      return hadAnyAudio ? combined : []
    }
    let cache = url.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Cache/peaks.json")
    return try await readAudioPeaks(
      url: url,
      durationMs: Int64(project.duration),
      cacheURL: cache,
      trackCancellation: true
    )
  }
}
