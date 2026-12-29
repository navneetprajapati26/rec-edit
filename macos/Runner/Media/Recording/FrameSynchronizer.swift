import AVFoundation
import CoreImage
import os

// Inputs are lock-protected. All scheduler and writer state is confined to queue.
final class FrameSynchronizer: @unchecked Sendable {
  typealias Frame = (time: CMTime, image: CVPixelBuffer)
  typealias Audio = (time: CMTime, sample: CMSampleBuffer)
  private struct Inputs {
    var camera: [Frame] = []
    var screen: [Frame] = []
    var audio: [Audio] = []
    var failure: String?
    var received = [0, 0]
    var dropped = 0
  }
  private let inputs = OSAllocatedUnfairLock(uncheckedState: Inputs())
  private let queue = DispatchQueue(label: "RECedit.render", qos: .userInitiated)
  private var compositor: VideoCompositor
  private var screenOnlyRenderer = LayerRenderer()
  private var screenOnlyPool: CVPixelBufferPool?
  private var screenOnlySize = CGSize.zero
  private var timer: DispatchSourceTimer?
  private var writer: VideoWriter?
  private var lastIndex: Int64 = -1
  private var epoch = CMTime.zero
  private var lastMeter = CMTime.zero
  private var lastSound = CMTime.zero
  private var lastLog = CMTime.zero
  private var rendered = 0
  private var written = 0
  private var ready = false
  private var failed = false

  enum Event {
    case ready, level(Double, Int64), failure(String), disconnected(String)
  }

  private var screenSize = CGSize.zero
  private var cameraSize = CGSize.zero
  private let cameraOnly: Bool
  private let screenOnly: Bool
  /// How many frames later the camera is written than the screen. Zero for a local camera.
  /// A phone's frames cross the Wi-Fi first; each one is still written at its capture time.
  private let cameraDelay: Int64
  private let targetProjectId: String?
  private let targetAssetId: String?
  private var scriptText: String?

  init(
    layout: CanvasLayout = .init(),
    cameraOnly: Bool = false,
    screenOnly: Bool = false,
    cameraDelay: Int64 = 0,
    scriptText: String? = nil,
    targetProjectId: String? = nil,
    targetAssetId: String? = nil
  ) throws {
    precondition(!(cameraOnly && screenOnly), "Cannot be both cameraOnly and screenOnly.")
    self.cameraOnly = cameraOnly
    self.screenOnly = screenOnly
    self.cameraDelay = cameraDelay
    self.scriptText = scriptText
    self.targetProjectId = targetProjectId
    self.targetAssetId = targetAssetId
    compositor = try VideoCompositor(layout: layout)
  }

  static var now: CMTime { CMClockGetTime(CMClockGetHostTimeClock()) }

  static func hostTime(_ pts: CMTime, _ clock: CMClock?) -> CMTime {
    guard let clock else { return pts }
    return CMSyncConvertTime(pts, from: clock, to: CMClockGetHostTimeClock())
  }

  static func index(elapsed: CMTime) -> Int64 {
    CMTimeConvertScale(elapsed, timescale: 30, method: .roundTowardNegativeInfinity).value
  }

  func video(_ image: CVPixelBuffer, at time: CMTime, camera: Bool) {
    guard time.isNumeric else { return }
    inputs.withLockUnchecked { values in
      values.received[camera ? 0 : 1] += 1
      if camera {
        if values.camera.count == 4 + Int(cameraDelay) { values.camera.removeFirst() }
        values.camera.append((time, image))
      } else {
        if values.screen.count == 3 { values.screen.removeFirst() }
        values.screen.append((time, image))
      }
    }
  }

  func audio(_ sample: CMSampleBuffer, at time: CMTime) {
    guard time.isNumeric else { return }
    inputs.withLockUnchecked { values in
      if values.audio.count >= 32 { values.audio.removeFirst(); values.dropped += 1 }
      values.audio.append((time, sample))
    }
  }

  var latestCamera: CVPixelBuffer? { inputs.withLockUnchecked { $0.camera.last?.image } }

  func disconnected(_ message: String) { inputs.withLockUnchecked { $0.failure = message } }

  /// A phone that leaves ends the preview, but never a recording: the last picture stays and
  /// the voice goes on.
  func phoneLeft(_ message: String) { queue.async { if self.writer == nil { self.disconnected(message) } } }

  /// Writes the camera frame that was newest at this moment.
  private func writeCamera(at index: Int64, waiting: Bool = false) throws {
    guard let writer else { return }
    let time = epoch + CMTime(value: index, timescale: 30)
    let frame = inputs.withLockUnchecked { values in
      values.camera.last { $0.time <= time } ?? values.camera.first
    }
    if let frame { try writer.appendCamera(frame.image, at: time, cameraTime: frame.time, waiting: waiting) }
  }

  private func renderScreenOnly(screen: CVPixelBuffer) throws -> CVPixelBuffer? {
    let size = compositor.layout.size(shortSide: 1080)
    if screenOnlyPool == nil || screenOnlySize != size {
      let attributes: [CFString: Any] = [
        kCVPixelBufferWidthKey: Int(size.width),
        kCVPixelBufferHeightKey: Int(size.height),
        kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
        kCVPixelBufferMetalCompatibilityKey: true,
        kCVPixelBufferIOSurfacePropertiesKey: [:] as NSDictionary,
      ]
      var pool: CVPixelBufferPool?
      guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool) == 0,
            let pool else {
        throw MediaFailure("Cannot allocate the screen preview buffer pool.")
      }
      screenOnlyPool = pool
      screenOnlySize = size
    }
    var buffer: CVPixelBuffer?
    let limit = [kCVPixelBufferPoolAllocationThresholdKey: 9] as CFDictionary
    let status = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, screenOnlyPool!, limit, &buffer)
    if status == kCVReturnWouldExceedAllocationThreshold { return nil }
    guard let buffer else { throw MediaFailure("Screen preview buffer allocation failed.") }
    try screenOnlyRenderer.draw(compositor.layout, screen: CIImage(cvPixelBuffer: screen), camera: nil, into: buffer)
    return buffer
  }

  func run(texture: PreviewTexture, emit: @escaping (Event) -> Void) {
    queue.async {
      self.epoch = Self.now
      self.lastLog = self.epoch
      let timer = DispatchSource.makeTimerSource(queue: self.queue)
      timer.schedule(deadline: .now() + .milliseconds(4), repeating: .nanoseconds(33_333_333), leeway: .milliseconds(1))
      timer.setEventHandler { [weak self] in
        guard let self, !self.failed else { return }
        do {
          try autoreleasepool { try self.tick(texture, emit) }
        } catch {
          self.failed = true
          emit(.failure(error.localizedDescription))
        }
      }
      self.timer = timer
      timer.resume()
    }
  }

  private func tick(_ texture: PreviewTexture, _ emit: (Event) -> Void) throws {
    // One short shared delay allows devices to deliver samples stamped before the output tick.
    let index = Self.index(elapsed: Self.now - epoch) - 2
    guard index > lastIndex else { return }
    let time = epoch + CMTime(value: index, timescale: 30)
    let snapshot = inputs.withLockUnchecked { values -> (Frame?, Frame?, [Audio], String?) in
      values.dropped += Int(index - lastIndex - 1)
      let audio = Array(values.audio.prefix { $0.time <= time })
      values.audio.removeFirst(audio.count)
      // Fast sources may already have evicted the ideal sample. Use the nearest retained one.
      return (values.camera.last { $0.time <= time } ?? values.camera.first,
              values.screen.last { $0.time <= time } ?? values.screen.first,
              audio, values.failure)
    }
    lastIndex = index
    if let failure = snapshot.3 { failed = true; emit(.disconnected(failure)); return }
    if let last = snapshot.2.last { lastSound = last.time }

    // A phone may stop for a while. Its last picture stays until it is back.
    let hasCamera = screenOnly
      || (snapshot.0 != nil && (cameraDelay > 0 || (time - snapshot.0!.time).seconds < 3))
    let hasScreen = cameraOnly || (snapshot.1 != nil && (time - snapshot.1!.time).seconds < 3)
    guard hasCamera, hasScreen, lastSound > .zero, (time - lastSound).seconds < 3 else {
      if ready || (time - epoch).seconds > 12 {
        if cameraOnly {
          throw MediaFailure("Waiting for media timed out. Check your camera and microphone access.")
        } else if screenOnly {
          throw MediaFailure("Waiting for media timed out. Check your screen and microphone access.")
        } else {
          throw MediaFailure("Waiting for media timed out. Check your camera, microphone and screen access.")
        }
      }
      return
    }

    let camera = screenOnly ? nil : snapshot.0
    let screen = cameraOnly ? nil : snapshot.1
    if let writer, (time - writer.start).seconds > 5 {
      let latestVideo = writer.lastVideo.isValid ? writer.lastVideo : writer.start
      let latestAudio = writer.lastAudio.isValid ? writer.lastAudio : writer.start
      if (time - min(latestAudio, latestVideo)).seconds > 5 {
        throw MediaFailure("The encoder stalled. Check disk space and device availability.")
      }
    }
    for audio in snapshot.2 { try writer?.append(audio.sample, at: audio.time) }
    if (time - lastMeter).seconds >= 0.099, let audio = snapshot.2.last {
      lastMeter = time
      emit(.level(Self.level(audio.sample), writer.map { Int64((time - $0.start).seconds * 1000) } ?? 0))
    }
    // A phone can be turned until recording starts, which changes its picture size.
    if writer == nil {
      if let screen {
        screenSize = CGSize(width: CVPixelBufferGetWidth(screen.image), height: CVPixelBufferGetHeight(screen.image))
      }
      if let camera {
        cameraSize = CGSize(width: CVPixelBufferGetWidth(camera.image), height: CVPixelBufferGetHeight(camera.image))
      }
    }
    try writer?.append(screen?.image, webcam: camera?.image, at: time, screenTime: screen?.time, cameraTime: camera?.time)
    if cameraDelay > 0 { try writeCamera(at: index - cameraDelay) }

    let frame: CVPixelBuffer?
    if screenOnly, let screen {
      frame = try renderScreenOnly(screen: screen.image)
    } else if let camera {
      frame = try compositor.render(screen: screen?.image, camera: camera.image)
    } else {
      frame = nil
    }
    guard let frame else {
      inputs.withLockUnchecked { $0.dropped += 1 }
      return
    }
    texture.publish(frame)
    if !ready { ready = true; emit(.ready) }
    rendered += 1
    #if DEBUG
    let interval = (time - lastLog).seconds
    if interval >= 5 {
      let counts = inputs.withLockUnchecked { values in
        defer { values.received = [0, 0]; values.dropped = 0 }
        return values.received + [values.dropped]
      }
      let total = writer?.written ?? 0
      let delta = writer.map { ($0.lastAudio - $0.lastVideo).seconds } ?? 0
      NSLog("FPS camera %.1f screen %.1f composed %.1f written %.1f | drops %d writer %d | %.1fs A/V %.3fs",
        Double(counts[0]) / interval, Double(counts[1]) / interval, Double(rendered) / interval,
        Double(total - written) / interval, counts[2], writer?.dropped ?? 0,
        writer.map { (time - $0.start).seconds } ?? 0, delta)
      written = total
      rendered = 0
      lastLog = time
    }
    #endif
  }

  private static func level(_ sample: CMSampleBuffer) -> Double {
    guard let block = sample.dataBuffer else { return 0 }
    var bytes: UnsafeMutablePointer<Int8>?
    var count = 0
    guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: &count,
      totalLengthOut: nil, dataPointerOut: &bytes) == noErr, let bytes, count >= 2 else { return 0 }
    let pcm = UnsafeRawBufferPointer(start: bytes, count: count).bindMemory(to: Int16.self)
    let power = pcm.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(pcm.count)
    return max(0, min(1, 1 + 10 * log10(max(power, 1) / 1073741824) / 60))
  }

  func updateLayout(_ layout: CanvasLayout) async throws {
    try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
      queue.async {
        do {
          guard self.writer == nil, self.ready, !self.failed else { throw MediaFailure("Preview unavailable.") }
          // Keep the pixel pool and CIContext during drags. A new aspect ratio needs new buffers.
          if self.compositor.layout.size(shortSide: 1080) == layout.size(shortSide: 1080) {
            self.compositor.layout = layout
          } else {
            self.compositor = try VideoCompositor(layout: layout)
            self.screenOnlyPool = nil
          }
          reply.resume()
        } catch { reply.resume(throwing: error) }
      }
    }
  }

  func updateScript(_ text: String?) async {
    await withCheckedContinuation { (reply: CheckedContinuation<Void, Never>) in
      queue.async {
        self.scriptText = text
        reply.resume()
      }
    }
  }

  func record() async throws {
    let snapshot: (layout: CanvasLayout, scriptText: String?)? = await withCheckedContinuation { reply in
      queue.async {
        guard self.ready, !self.failed, self.writer == nil else {
          reply.resume(returning: nil)
          return
        }
        reply.resume(returning: (self.compositor.layout, self.scriptText))
      }
    }
    guard let snapshot else { throw MediaFailure("Preview unavailable.") }

    let outputDir: URL
    let projectID: String
    let assetID: String?

    if let targetProjectId {
      let folder = try await ProjectStorageService.shared.location(targetProjectId)
      _ = try ProjectStorageService.read(folder)
      let assetsDir = folder.appendingPathComponent("Media/Assets")
      try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)
      let resolvedAssetId = targetAssetId ?? UUID().uuidString
      guard UUID(uuidString: resolvedAssetId) != nil else {
        throw MediaFailure("Invalid target asset identifier.")
      }
      outputDir = assetsDir
      projectID = targetProjectId
      assetID = resolvedAssetId
    } else {
      let mode = cameraOnly ? "camera_only" : (screenOnly ? "screen_only" : "screen_camera")
      let initialScript: ProjectScript?
      if let text = snapshot.scriptText, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        let script = ProjectScript(text: text, updatedAt: Date().timeIntervalSince1970, version: 1)
        try script.validate()
        initialScript = script
      } else {
        initialScript = nil
      }
      let (project, folder) = try await ProjectStorageService.shared.create(
        layout: snapshot.layout, recordingMode: mode, script: initialScript)
      outputDir = folder.appendingPathComponent("Media")
      projectID = project.id
      assetID = nil
    }

    try await record {
      try VideoWriter(
        start: Self.now,
        directory: outputDir,
        screenSize: self.screenSize,
        cameraSize: self.cameraSize,
        projectID: projectID,
        targetAssetID: assetID,
        cameraOnly: self.cameraOnly,
        screenOnly: self.screenOnly,
        cameraFollows: self.cameraDelay > 0
      )
    }
  }

  /// The writer is made on the render queue, so its start time and sizes match the frames.
  func record(with make: @escaping () throws -> VideoWriter) async throws {
    try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
      queue.async {
        do {
          guard self.ready, !self.failed, self.writer == nil else { throw MediaFailure("Preview unavailable.") }
          self.writer = try make()
          reply.resume()
        } catch { reply.resume(throwing: error) }
      }
    }
  }

  func stop() async -> VideoWriter? {
    await withCheckedContinuation { reply in
      queue.async {
        self.timer?.cancel()
        self.timer = nil
        // The camera track is behind. Fill it up to the last screen frame.
        if self.cameraDelay > 0, self.lastIndex >= 0 {
          for index in max(0, self.lastIndex - self.cameraDelay + 1)...self.lastIndex {
            try? self.writeCamera(at: index, waiting: true)
          }
        }
        let writer = self.writer
        self.writer = nil
        reply.resume(returning: writer)
      }
    }
  }
}
