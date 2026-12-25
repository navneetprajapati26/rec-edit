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
      edit = try await EditComposition.make(saved,media)
      layout = saved.edit.layout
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

  func waveform(_ id: String) async throws -> [Double] {
    let (project, url) = try await storage.load(id)
    let cache = url.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Cache/peaks.json")
    if let data = try? Data(contentsOf: cache), let saved = try? JSONDecoder().decode([Double].self,from: data) { return saved }
    let asset = AVURLAsset(url: url)
    guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return [] }
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track,outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM,
      AVLinearPCMBitDepthKey: 16,AVLinearPCMIsFloatKey: false,AVLinearPCMIsNonInterleaved: false])
    guard reader.canAdd(output) else { return [] }
    reader.add(output)
    waveformReader = reader
    guard reader.startReading() else { return [] }
    var peaks = [Double](repeating: 0,count: min(16000,Int(project.duration/30)+1))
    var count = 0
    while let sample = output.copyNextSampleBuffer() {
      if let buffer = sample.dataBuffer {
        var size = 0
        var bytes: UnsafeMutablePointer<Int8>?
        if CMBlockBufferGetDataPointer(buffer,atOffset: 0,lengthAtOffsetOut: &size,totalLengthOut: nil,
                                       dataPointerOut: &bytes) == noErr, let bytes {
          let values = UnsafeRawBufferPointer(start: bytes,count: size).bindMemory(to: Int16.self)
          let index = Int(sample.presentationTimeStamp.seconds*1000*Double(peaks.count)/Double(project.duration))
          if peaks.indices.contains(index) {
            for i in stride(from: 0,to: values.count,by: 8) {
              peaks[index] = max(peaks[index],abs(Double(values[i]))/32768)
            }
          }
        }
      }
      count += 1
      if count % 32 == 0 { await Task.yield() }
    }
    guard reader.status == .completed else { return [] }
    waveformReader = nil
    try? JSONEncoder().encode(peaks).write(to: cache,options: .atomic)
    return peaks
  }
}
