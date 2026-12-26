import AVKit
import FlutterMacOS
import CoreImage
import Testing
@testable import FrameCast

struct RunnerTests {
  @Test func speechGroupingAndEnergy() {
    let tokens: [SpeechWordToken] = [
      // Sentence 1: punctuation break after "world."
      SpeechWordToken(text: "Hello", startMs: 0, endMs: 200, confidence: 0.8),
      SpeechWordToken(text: "world.", startMs: 220, endMs: 420, confidence: 1.0),
      // Sentence 2: pause break >= 450 ms after "here"
      SpeechWordToken(text: "Start", startMs: 500, endMs: 700, confidence: 0.6),
      SpeechWordToken(text: "here", startMs: 720, endMs: 900, confidence: 0.8),
      SpeechWordToken(text: "next", startMs: 1400, endMs: 1600, confidence: 0.9),
      // Sentence 3: max duration break (> 12_000 ms)
      SpeechWordToken(text: "line", startMs: 13_700, endMs: 14_000, confidence: 0.5),
      // Empty token ignored
      SpeechWordToken(text: "   ", startMs: 14_010, endMs: 14_050, confidence: 1.0),
    ]
    // 50 ms buckets spanning 0..14_050 ms (282 buckets)
    var envelope = [Double](repeating: 0.1, count: 282)
    envelope[4] = 0.75 // 200..250 ms
    envelope[12] = 0.42 // 600..650 ms
    envelope[29] = 0.95 // 1450..1500 ms
    envelope[276] = 0.66 // 13800..13850 ms

    let segments = SpeechAnalysisService.groupSegments(tokens, offsetMs: 1000, envelope: envelope)
    #expect(segments.count == 4)
    #expect(segments[0].text == "Hello world.")
    #expect(segments[0].start == 1000 && segments[0].end == 1420)
    #expect(abs((segments[0].confidence ?? 0) - 0.9) < 0.0001)
    #expect(abs((segments[0].energyPeak ?? 0) - 0.75) < 0.0001)

    #expect(segments[1].text == "Start here")
    #expect(segments[1].start == 1500 && segments[1].end == 1900)
    #expect(abs((segments[1].confidence ?? 0) - 0.7) < 0.0001)
    #expect(abs((segments[1].energyPeak ?? 0) - 0.42) < 0.0001)

    #expect(segments[2].text == "next")
    #expect(segments[2].start == 2400 && segments[2].end == 2600)
    #expect(abs((segments[2].energyPeak ?? 0) - 0.95) < 0.0001)

    #expect(segments[3].text == "line")
    #expect(segments[3].start == 14_700 && segments[3].end == 15_000)
    #expect(abs((segments[3].energyPeak ?? 0) - 0.66) < 0.0001)

    // Closing quote after punctuation still breaks sentence.
    let quoted = SpeechAnalysisService.groupSegments([
      SpeechWordToken(text: "Done!\"", startMs: 0, endMs: 200, confidence: 0.9),
      SpeechWordToken(text: "Again", startMs: 250, endMs: 500, confidence: 0.8),
    ], offsetMs: 0, envelope: [])
    #expect(quoted.count == 2)
    #expect(quoted[0].energyPeak == nil && quoted[1].energyPeak == nil)
    #expect(SpeechAnalysisService.groupSegments([], offsetMs: 500, envelope: [0.5]).isEmpty)
  }

  @Test func speechCacheKeyAndRecord() throws {
    let baseSpans = [AudioSpan(start: 0, end: 1000), AudioSpan(start: 2000, end: 4000)]
    let k0 = SpeechAnalysisService.cacheKey(
      path: "/a/Media/sources.mov", trackID: 3, inode: 10, size: 500, modified: 100.0,
      locale: "en_US", spans: baseSpans)
    let kSame = SpeechAnalysisService.cacheKey(
      path: "/a/Media/sources.mov", trackID: 3, inode: 10, size: 500, modified: 100.0,
      locale: "en_US", spans: baseSpans)
    let kSize = SpeechAnalysisService.cacheKey(
      path: "/a/Media/sources.mov", trackID: 3, inode: 10, size: 501, modified: 100.0,
      locale: "en_US", spans: baseSpans)
    let kMtime = SpeechAnalysisService.cacheKey(
      path: "/a/Media/sources.mov", trackID: 3, inode: 10, size: 500, modified: 101.0,
      locale: "en_US", spans: baseSpans)
    let kLocale = SpeechAnalysisService.cacheKey(
      path: "/a/Media/sources.mov", trackID: 3, inode: 10, size: 500, modified: 100.0,
      locale: "en_GB", spans: baseSpans)
    let kSpans = SpeechAnalysisService.cacheKey(
      path: "/a/Media/sources.mov", trackID: 3, inode: 10, size: 500, modified: 100.0,
      locale: "en_US", spans: [AudioSpan(start: 0, end: 1200)])
    #expect(k0 == kSame)
    #expect(k0.hasSuffix("|v1"))
    #expect(k0 != kSize && k0 != kMtime && k0 != kLocale && k0 != kSpans)

    let mediaURL = URL(fileURLWithPath: "/tmp/proj/Media/sources.mov")
    #expect(SpeechAnalysisService.cacheDirectory(for: mediaURL).path == "/tmp/proj/Cache")

    let segment = SpeechSegment(start: 100, end: 500, text: "Test", confidence: 0.9, energyPeak: 0.4)
    let record = SpeechCacheRecord(key: k0, locale: "en_US", segments: [StoredSpeechSegment(segment)])
    let decoded = try JSONDecoder().decode(SpeechCacheRecord.self, from: JSONEncoder().encode(record))
    #expect(decoded == record)
    #expect(decoded.segments.first?.speechSegment == segment)
  }

  @Test @MainActor func speechAvailabilityReturnsValidJSON() throws {
    let service = SpeechAnalysisService()
    let json = service.availability(locale: "en_US")
    let obj = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    #expect(obj["available"] is Bool)
    #expect(obj["supportsOnDevice"] is Bool)
    #expect(obj["authorizationStatus"] is String)
    #expect(obj["locale"] as? String == "en_US")
    #expect(obj.keys.contains("reason"))
    #expect(service.fraction("missing") == 0)
  }

  @Test func quietWindows() {
    #expect(QuietDetector.db(0) == -120)
    #expect(abs(QuietDetector.db(0.01) + 20) < 0.001)
    let options = AudioRequest(operation:"a",projectId:"p",spans:[],threshold:-40,minimum:1500,before:200,after:250,pause:300,adaptive:true)
    var d = QuietDetector(options)
    var ms:Int64 = 0
    func feed(_ n:Int,_ power:Double) {
      for _ in 0..<n { d.window(ms,ms+20,power); ms += 20 }
    }
    feed(100,0);feed(100,0.1);feed(20,0);feed(100,0.02)
    feed(150,0.000001);feed(50,0.01);feed(90,0)
    d.finish()
    #expect(d.result.count == 3)
    #expect(d.result.first?.cutStart == 250 && d.result.first?.cutEnd == 1800)
    #expect(d.result[1].duration == 3000)
    #expect(d.result.last?.end == ms)
    var voice = QuietDetector(options)
    for i:Int64 in 0..<300 { voice.window(i*20,i*20+20,0.1) }
    voice.finish()
    #expect(voice.result.isEmpty)
  }

  @Test func layout() {
    let layout = VideoLayout()
    let box = layout.coreImageRect(layout.camera)
    #expect(box == CGRect(x: 1646, y: 8, width: 262, height: 262))
    let wide = CGSize(width: 1600, height: 900)
    let fit = layout.placement(wide, in: layout.screen, fill: false)
    #expect(fit.width == 1632 && fit.height == 918 && fit.midY == 540)
    let fill = layout.placement(wide, in: box, fill: true)
    #expect(fill.width > box.width && fill.height == box.height && fill.midX == box.midX)
  }

  @Test @MainActor func staticDesktopAndTextureCleanup() async throws {
    let registry = TestRegistry()
    let texture = PreviewTexture(registry)
    let frames = try FrameSynchronizer()
    var image: CVPixelBuffer?
    CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &image)
    let frame = try #require(image)
    let now = FrameSynchronizer.now
    frames.video(frame, at: now, camera: false)
    frames.run(texture: texture) { _ in }
    for _ in 0..<24 {
      let time = FrameSynchronizer.now
      frames.video(frame, at: time, camera: true)
      frames.audio(try silence(at: time), at: time)
      try await Task.sleep(for: .milliseconds(35))
    }
    var portrait = CanvasLayout(width: 1080, height: 1920)
    try await frames.updateLayout(portrait)
    portrait.color = "F7B381"
    try await frames.updateLayout(portrait)
    for _ in 0..<30 {
      if let buffer = texture.copyPixelBuffer()?.takeRetainedValue(), CVPixelBufferGetHeight(buffer) == 1920 { break }
      try await Task.sleep(for: .milliseconds(30))
    }
    let changed = try #require(texture.copyPixelBuffer()?.takeRetainedValue())
    #expect(CVPixelBufferGetWidth(changed) == 1080 && CVPixelBufferGetHeight(changed) == 1920)
    _ = await frames.stop()
    #expect(registry.updates > 1)
    #expect(texture.copyPixelBuffer()?.takeRetainedValue() != nil)
    texture.unregister()
    #expect(registry.removed)
    #expect(texture.copyPixelBuffer() == nil)
    do {
      try await FrameSynchronizer().record()
      Issue.record("Recording before preview should fail")
    } catch is MediaFailure {}
  }

  @Test func timing() {
    #expect(FrameSynchronizer.index(elapsed: CMTime(value: 999, timescale: 30000)) == 0)
    #expect(FrameSynchronizer.index(elapsed: CMTime(value: 1, timescale: 30)) == 1)
    #expect(FrameSynchronizer.index(elapsed: CMTime(value: 3600, timescale: 1)) == 108000)
  }

  @Test func transitions() {
    #expect(RecordingManager.allows(.previewing, .recording))
    #expect(RecordingManager.allows(.recording, .finalizing))
    #expect(!RecordingManager.allows(.idle, .recording))
    #expect(!RecordingManager.allows(.recording, .recording))
    #expect(!RecordingManager.allows(.finalizing, .idle))
  }

  private func silence(at time: CMTime) throws -> CMSampleBuffer {
    let format = try #require(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 44100,
                                            channels: 1, interleaved: true))
    let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1470))
    pcm.frameLength = 1470
    memset(pcm.int16ChannelData![0], 0, 2940)
    var sample: CMSampleBuffer?
    var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 44100),
                                     presentationTimeStamp: time, decodeTimeStamp: .invalid)
    var size = 2
    let status = CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false,
      makeDataReadyCallback: nil, refcon: nil, formatDescription: format.formatDescription,
      sampleCount: 1470, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
      sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample)
    #expect(status == noErr)
    let result = try #require(sample)
    let copied = CMSampleBufferSetDataBufferFromAudioBufferList(result, blockBufferAllocator: nil,
      blockBufferMemoryAllocator: nil, flags: 0, bufferList: pcm.audioBufferList)
    #expect(copied == noErr)
    CMSampleBufferSetDataReady(result)
    return result
  }

  @Test func encodeAndReadBack() async throws {
    var input: CVPixelBuffer?
    CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &input)
    let image = try #require(input)
    CIContext().render(CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 180)),
                       to: image)
    let compositor = try VideoCompositor()
    let frame = try #require(try compositor.render(screen: image, camera: image))
    #expect(CVPixelBufferGetWidth(frame) == 1920 && CVPixelBufferGetHeight(frame) == 1080)
    CVPixelBufferLockBaseAddress(frame, .readOnly)
    let pixels = try #require(CVPixelBufferGetBaseAddress(frame)?.assumingMemoryBound(to: UInt8.self))
    let stride = CVPixelBufferGetBytesPerRow(frame)
    let navy = pixels[100 * stride + 1800 * 4]
    let webcam = pixels[930 * stride + 1780 * 4]
    let desktop = pixels[540 * stride + 800 * 4]
    CVPixelBufferUnlockBaseAddress(frame, .readOnly)
    #expect(navy < 60 && webcam > 230 && desktop > 230)
    let start = FrameSynchronizer.now
    let writer = try VideoWriter(start: start, directory: FileManager.default.temporaryDirectory, cameraSize: CGSize(width: 320,height: 180))
    for index in 0..<30 {
      let time = start + CMTime(value: Int64(index), timescale: 30)
      try writer.append(frame, webcam: image, at: time)
      try writer.append(silence(at: time), at: time)
      try await Task.sleep(for: .milliseconds(33))
    }
    let movie = try await writer.finish()
    let url = URL(fileURLWithPath: movie.path)
    defer { try? FileManager.default.removeItem(at: url) }
    #expect(movie.durationMs >= 900 && movie.durationMs <= 1100)
    let asset = AVURLAsset(url: url)
    let generator = AVAssetImageGenerator(asset: asset)
    let decoded = try await generator.image(at: .zero).image
    #expect(decoded.width == 1920 && decoded.height == 1080)
    try await verifyPlayer(url)
    try await verifyProject(url)
  }

  private func verifyProject(_ source: URL) async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let storage = ProjectStorageService(base: base, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    let (project, folder) = try await storage.create(layout: .init())
    let url = folder.appendingPathComponent(project.media)
    try FileManager.default.copyItem(at: source, to: url)
    var saved = try await storage.finalize(project.id)
    #expect(saved.trackIDs.count == 3)
    saved.edit.ranges = [[0,300],[500,850]]
    saved.edit.layout.camera.x = 800
    try await storage.save(saved.id, edit: saved.edit)
    let reopened = try ProjectStorageService.read(folder)
    #expect(reopened.edit == saved.edit)
    #expect(reopened.editedDuration == 650)
    let previous = try MovieProject.decode(Data(contentsOf: folder.appendingPathComponent("Backups/previous.json")))
    #expect(previous.editedDuration > reopened.editedDuration)
    let timeline = try await EditComposition.make(reopened,url)
    try await verifyEditor(reopened,url,timeline,storage)
    let output = base.appendingPathComponent("test.mp4")
    let settings = ExportOptions(height: 720,fps: 30,hevc: false,mbps: 4)
    try await MovieExport().write(timeline,edit: reopened.edit,options: settings,to: output)
    let asset = AVURLAsset(url: output)
    let image = try await AVAssetImageGenerator(asset: asset).image(at: CMTime(value: 2,timescale: 5)).image
    #expect(image.width == 1280 && image.height == 720)
    // The fixture contains a white desktop. A dimensions-only test would miss a blank render.
    let pixels = CIImage(cgImage: image)
    var sample = [UInt8](repeating: 0,count: 4)
    CIContext().render(pixels,toBitmap: &sample,rowBytes: 4,bounds: CGRect(x: 420,y: 360,width: 1,height: 1),
                       format: .RGBA8,colorSpace: VideoLayout.space)
    #expect(sample[0] > 200)
    let legacy = try await storage.add(output)
    #expect(legacy.flattened && legacy.channels > 0)
    let cache = MediaCache(storage: storage)
    let thumbnail = try await cache.thumbnail(legacy.id,time: -1,token: 0,timeline: nil,project: nil)
    #expect(FileManager.default.fileExists(atPath: thumbnail))
    let peaks = try await cache.waveform(legacy.id)
    #expect(!peaks.isEmpty)
    let copy = try await storage.manage(legacy.id,action: .duplicate,name: "")
    _ = try await storage.manage(copy,action: .rename,name: "Reopened")
    _ = try await storage.manage(copy,action: .trash,name: "")
    _ = try await storage.manage(copy,action: .restore,name: "")
    let (restored, flatSource) = try await storage.load(copy)
    #expect(restored.name == "Reopened")
    var trimmed = restored
    trimmed.edit.ranges = [[50,200],[300,550]]
    let flat = try await EditComposition.make(trimmed,flatSource)
    let second = base.appendingPathComponent("flattened.mp4")
    try await MovieExport().write(flat,edit: trimmed.edit,options: settings,to: second)
    #expect(FileManager.default.fileExists(atPath: second.path))
    let original = try Data(contentsOf: output)
    let cancelled = MovieExport()
    cancelled.cancel()
    do {
      try await cancelled.write(timeline,edit: reopened.edit,options: settings,to: output)
      Issue.record("Cancelled export succeeded")
    } catch is CancellationError {}
    let intact = try Data(contentsOf: output)
    #expect(original == intact)
    let metadata = folder.appendingPathComponent("project.json")
    try Data("invalid".utf8).write(to: metadata,options: .atomic)
    _ = try await storage.manage(project.id,action: .recover,name: "")
    let recovered = try ProjectStorageService.read(folder)
    #expect(recovered.status == "ready")
    #expect(recovered.edit.ranges == reopened.edit.ranges)
    try FileManager.default.removeItem(at: url)
    do {
      _ = try await storage.load(project.id)
      Issue.record("Missing media should fail")
    } catch is MediaFailure {}
  }

  @MainActor private func verifyEditor(_ project: MovieProject, _ url: URL, _ timeline: EditComposition,
                                        _ storage: ProjectStorageService) async throws {
    let registry = TestRegistry()
    let session = EditorSession(project,url: url,timeline: timeline,registry: registry,storage: storage)
    defer { session.close() }
    let sampler=FrameSampler()
    let settings=try project.edit.jsonString()
    let images=try await sampler.sample(project,url:url,editJson:settings,source:"composite",times:[100,350],width:640,height:360,png:true,quality:1,measure:false)
    #expect(images.count==2 && images[0].width==640 && images[0].height==360)
    #expect(abs(images[1].actualMs-350)<=35)
    #expect(images[0].image.data.starts(with:[137,80,78,71]))
    for source in ["screen","webcam"] {
      let raw=try await sampler.sample(project,url:url,editJson:settings,source:source,times:[0],width:320,height:240,png:false,quality:0.85,measure:false)
      #expect(raw[0].image.data.starts(with:[255,216]))
      let luma=try await sampler.sample(project,url:url,editJson:settings,source:source,times:[100,200],width:160,height:90,png:false,quality:0.85,measure:true)
      #expect(luma[1].change < 0.05 && luma[1].image.data.isEmpty)
    }
    #expect(FrameSampler.difference([0,255],[255,0]) == 1)
    let service = AudioAnalysisService()
    let options = AudioRequest(operation:"test",projectId:project.id,spans:[AudioSpan(start:0,end:300),AudioSpan(start:500,end:850)],threshold:-40,minimum:100,before:20,after:20,pause:50,adaptive:true)
    let silence = try await service.analyze(options,project,url)
    #expect(!silence.isEmpty && silence.allSatisfy { $0.end <= 300 || $0.start >= 500 })
    #expect(service.fraction("test") == 1)
    var repeated = options
    repeated.operation = "cached"
    let cached = try await service.analyze(repeated,project,url)
    #expect(cached == silence)
    var longMinimum = options
    longMinimum.minimum = 1500
    let filtered = try await service.analyze(longMinimum,project,url)
    #expect(filtered.isEmpty)
    var long = options
    long.operation = "cancel"
    long.spans = Array(repeating: AudioSpan(start:0,end:300),count:100)
    let pending = Task { try await service.analyze(long,project,url) }
    try await Task.sleep(for: .milliseconds(10))
    service.cancel("cancel")
    do {
      _ = try await pending.value
      Issue.record("Cancelled analysis completed")
    } catch is CancellationError {}
    var draft = project.edit
    draft.ranges = [[0,200]]
    try await session.preview(draft)
    #expect(session.previewing && session.project.edit == project.edit)
    try await session.flush()
    try await session.preview(nil)
    #expect(!session.previewing && session.timeline.duration == timeline.duration)
    for _ in 0..<50 {
      if registry.updates > 0 { break }
      try await Task.sleep(for: .milliseconds(50))
    }
    #expect(registry.updates > 0)
    let first = registry.updates
    var changed = project.edit
    changed.layout.color = "FF0000"
    try await session.apply(changed,number: 1)
    try await Task.sleep(for: .milliseconds(850))
    #expect(registry.updates > first)
    let (latest, _) = try await storage.load(project.id)
    #expect(latest.edit == changed)
    session.command(.playPause,0)
    try await Task.sleep(for: .milliseconds(350))
    #expect(session.player.currentTime().seconds > 0)
  }

  @Test func projectSchema() throws {
    var project = MovieProject(name: "Sample")
    project.version = 0
    let migrated = try MovieProject.decode(JSONEncoder().encode(project))
    #expect(migrated.version == 1)
    #expect(migrated.recordingMode == nil && !migrated.isCameraOnly && migrated.script == nil)
    // Legacy v1 JSON without recordingMode/script fields decodes cleanly.
    var dict = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(migrated)) as? [String: Any])
    dict.removeValue(forKey: "recordingMode")
    dict.removeValue(forKey: "script")
    let legacyDecoded = try MovieProject.decode(JSONSerialization.data(withJSONObject: dict))
    #expect(!legacyDecoded.isCameraOnly && legacyDecoded.script == nil)
    // Camera-only + script round-trip.
    project.version = 1
    project.recordingMode = "camera_only"
    project.script = ProjectScript(text: "Hello YouTube!", updatedAt: 1234.5, version: 1)
    let roundTripped = try MovieProject.decode(JSONEncoder().encode(project))
    #expect(roundTripped.isCameraOnly && roundTripped.script == project.script)
    // Invalid recordingMode rejected.
    project.recordingMode = "invalid_mode"
    #expect(throws: MediaFailure.self) { try MovieProject.decode(JSONEncoder().encode(project)) }
    project.recordingMode = "camera_only"
    // Oversized script rejected.
    project.script = ProjectScript(text: String(repeating: "a", count: ProjectScript.maxBytes + 1), updatedAt: 1, version: 1)
    #expect(throws: MediaFailure.self) { try MovieProject.decode(JSONEncoder().encode(project)) }
    project.script = nil
    project.version = 99
    #expect(throws: MediaFailure.self) { try MovieProject.decode(JSONEncoder().encode(project)) }
    #expect(CanvasLayout().size(shortSide: 720) == CGSize(width: 1280, height: 720))
    var portrait = CanvasLayout()
    portrait.width = 1080
    portrait.height = 1920
    #expect(portrait.size(shortSide: 1080) == CGSize(width: 1080, height: 1920))
  }

  @Test func cameraOnlyRecordEditSampleExport() async throws {
    var input: CVPixelBuffer?
    CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &input)
    let cameraBuffer = try #require(input)
    CIContext().render(CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 180)),
                       to: cameraBuffer)
    // Ensure VideoCompositor handles nil screen buffer.
    var layout = CanvasLayout()
    layout.screen.visible = false
    layout.camera = LayerStyle(x: 0, y: 0, width: 1920, height: 1080, radius: 0, fill: true)
    let compositor = try VideoCompositor(layout: layout)
    let preview = try #require(try compositor.render(screen: nil, camera: cameraBuffer))
    #expect(CVPixelBufferGetWidth(preview) == 1920 && CVPixelBufferGetHeight(preview) == 1080)

    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let storage = ProjectStorageService(base: base, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    let script = ProjectScript(text: "Intro talking points", updatedAt: Date().timeIntervalSince1970, version: 1)
    let (project, folder) = try await storage.create(
      layout: layout, recordingMode: "camera_only", script: script)
    let start = FrameSynchronizer.now
    let writer = try VideoWriter(start: start, directory: folder.appendingPathComponent("Media"),
                                 cameraSize: CGSize(width: 320, height: 180),
                                 projectID: project.id, storage: storage, cameraOnly: true)
    for index in 0..<30 {
      let time = start + CMTime(value: Int64(index), timescale: 30)
      try writer.append(nil, webcam: cameraBuffer, at: time)
      try writer.append(silence(at: time), at: time)
      try await Task.sleep(for: .milliseconds(33))
    }
    let result = try await writer.finish()
    let movieURL = URL(fileURLWithPath: result.path)
    let rawAsset = AVURLAsset(url: movieURL)
    #expect(try await rawAsset.loadTracks(withMediaType: .video).count == 1)
    #expect(try await rawAsset.loadTracks(withMediaType: .audio).count == 1)

    let loaded = try await storage.load(project.id).0
    #expect(loaded.status == "ready")
    #expect(loaded.isCameraOnly)
    #expect(loaded.script?.text == "Intro talking points")
    #expect(loaded.trackIDs["camera"] != nil)
    #expect(loaded.trackIDs["audio"] != nil)
    #expect(loaded.trackIDs["screen"] == nil)

    // Test saveScript update and summary fields.
    try await storage.saveScript(project.id, text: "Updated script text")
    let updated = try ProjectStorageService.read(folder)
    #expect(updated.script?.text == "Updated script text")
    let backup = try MovieProject.decode(Data(contentsOf: folder.appendingPathComponent("Backups/previous.json")))
    #expect(backup.script?.text == "Intro talking points")

    let listJson = try await storage.list()
    let entry = try #require(listJson.compactMap {
      try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
    }.first { ($0["id"] as? String) == project.id })
    #expect(entry["recordingMode"] as? String == "camera_only")
    #expect(entry["hasScript"] as? Bool == true)

    // EditComposition has a single "camera" source layer.
    let timeline = try await EditComposition.make(updated, movieURL)
    #expect(timeline.sources.count == 1 && timeline.sources[0].role == "camera")
    #expect(timeline.audio != nil)

    // FrameSampler: webcam & composite succeed, screen throws.
    let sampler = FrameSampler()
    let editJson = try updated.edit.jsonString()
    let webcamSamples = try await sampler.sample(updated, url: movieURL, editJson: editJson,
      source: "webcam", times: [0], width: 320, height: 180, png: false, quality: 0.85, measure: false)
    #expect(webcamSamples.count == 1 && webcamSamples[0].image.data.starts(with: [255, 216]))
    let compositeSamples = try await sampler.sample(updated, url: movieURL, editJson: editJson,
      source: "composite", times: [100], width: 640, height: 360, png: true, quality: 1, measure: false)
    #expect(compositeSamples.count == 1 && compositeSamples[0].width == 640 && compositeSamples[0].height == 360)
    do {
      _ = try await sampler.sample(updated, url: movieURL, editJson: editJson,
        source: "screen", times: [0], width: 320, height: 180, png: false, quality: 0.85, measure: false)
      Issue.record("Expected screen sample on camera-only project to fail")
    } catch is MediaFailure {}

    // Export to MP4 and verify playable, size, duration, white pixel, and audio.
    let mp4URL = base.appendingPathComponent("camera_only.mp4")
    let options = ExportOptions(height: 720, fps: 30, hevc: false, mbps: 4)
    try await MovieExport().write(timeline, edit: updated.edit, options: options, to: mp4URL)
    let exported = AVURLAsset(url: mp4URL)
    #expect(try await exported.load(.isPlayable))
    #expect(abs(try await exported.load(.duration).seconds - timeline.duration.seconds) < 0.15)
    #expect(try await !exported.loadTracks(withMediaType: .audio).isEmpty)
    let decoded = try await AVAssetImageGenerator(asset: exported).image(at: .zero).image
    #expect(decoded.width == 1280 && decoded.height == 720)
    var sample = [UInt8](repeating: 0, count: 4)
    CIContext().render(CIImage(cgImage: decoded), toBitmap: &sample, rowBytes: 4,
                       bounds: CGRect(x: 640, y: 360, width: 1, height: 1),
                       format: .RGBA8, colorSpace: VideoLayout.space)
    #expect(sample[0] > 200)

    // Clearing script removes it and updates summary hasScript.
    try await storage.saveScript(project.id, text: "   ")
    let cleared = try ProjectStorageService.read(folder)
    #expect(cleared.script == nil)
    let afterClear = try await storage.list()
    let clearedEntry = try #require(afterClear.compactMap {
      try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
    }.first { ($0["id"] as? String) == project.id })
    #expect(clearedEntry["hasScript"] as? Bool == false)
  }

  private func writeSolidMP4(to url: URL, color: CIColor, durationSeconds: Double = 0.6,
                             fps: Int = 30, size: CGSize = CGSize(width: 320, height: 180),
                             includeAudio: Bool = false) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let videoSettings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: Int(size.width),
      AVVideoHeightKey: Int(size.height),
    ]
    let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    videoInput.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: videoInput,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: Int(size.width),
        kCVPixelBufferHeightKey as String: Int(size.height),
      ]
    )
    writer.add(videoInput)
    var audioInput: AVAssetWriterInput?
    if includeAudio {
      let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: 44100,
        AVNumberOfChannelsKey: 1,
        AVEncoderBitRateKey: 64000,
      ])
      input.expectsMediaDataInRealTime = false
      writer.add(input)
      audioInput = input
    }
    guard writer.startWriting() else { throw writer.error ?? MediaFailure("Failed to start test MP4 writer.") }
    writer.startSession(atSourceTime: .zero)
    let frameCount = Int((durationSeconds * Double(fps)).rounded())
    var rawBuffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA, nil, &rawBuffer)
    let pixelBuffer = try #require(rawBuffer)
    CIContext().render(
      CIImage(color: color).cropped(to: CGRect(origin: .zero, size: size)),
      to: pixelBuffer,
      bounds: CGRect(origin: .zero, size: size),
      colorSpace: VideoLayout.space
    )
    for index in 0..<frameCount {
      while !videoInput.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
      let pts = CMTime(value: Int64(index), timescale: CMTimeScale(fps))
      #expect(adaptor.append(pixelBuffer, withPresentationTime: pts))
    }
    videoInput.markAsFinished()
    if let audioInput {
      let audioChunks = max(1, Int((durationSeconds * 30).rounded()))
      for index in 0..<audioChunks {
        while !audioInput.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
        let pts = CMTime(value: Int64(index), timescale: 30)
        #expect(audioInput.append(try silence(at: pts)))
      }
      audioInput.markAsFinished()
    }
    await writer.finishWriting()
    guard writer.status == .completed else {
      throw writer.error ?? MediaFailure("Failed to finish test MP4 writer.")
    }
  }

  @Test func visualClipValidation() throws {
    let validID = UUID().uuidString
    func makeClip(
      id: String = validID,
      relativeMediaPath: String? = nil,
      mediaDurationMs: Int64 = 1000,
      sourceStartMs: Int64 = 0,
      sourceEndMs: Int64 = 1000,
      timelineStartMs: Int64 = 0,
      timelineEndMs: Int64 = 1000,
      volume: Double = 0.0,
      fitMode: String = "fit",
      origin: String = "imported",
      prompt: String? = nil,
      transcriptRef: String? = nil
    ) -> VisualClip {
      VisualClip(
        id: id,
        label: "Clip",
        relativeMediaPath: relativeMediaPath ?? "Media/Visuals/\(id).mp4",
        mediaDurationMs: mediaDurationMs,
        sourceStartMs: sourceStartMs,
        sourceEndMs: sourceEndMs,
        timelineStartMs: timelineStartMs,
        timelineEndMs: timelineEndMs,
        muted: true,
        volume: volume,
        fitMode: fitMode,
        origin: origin,
        prompt: prompt,
        transcriptRef: transcriptRef
      )
    }

    let valid = makeClip()
    try valid.validate(projectDuration: 2000)

    // Path traversal & wrong extensions/locations.
    #expect(throws: MediaFailure.self) {
      try makeClip(relativeMediaPath: "Media/Visuals/../\(validID).mp4").validate(projectDuration: 2000)
    }
    #expect(throws: MediaFailure.self) {
      try makeClip(relativeMediaPath: "Media/Visuals/\(validID).mkv").validate(projectDuration: 2000)
    }
    #expect(throws: MediaFailure.self) {
      try makeClip(relativeMediaPath: "Media/\(validID).mp4").validate(projectDuration: 2000)
    }
    #expect(throws: MediaFailure.self) {
      try makeClip(relativeMediaPath: "Media/Visuals/sub/\(validID).mp4").validate(projectDuration: 2000)
    }
    #expect(throws: MediaFailure.self) {
      try makeClip(relativeMediaPath: "Media/Visuals/\(UUID().uuidString).mp4").validate(projectDuration: 2000)
    }
    #expect(throws: MediaFailure.self) {
      try makeClip(id: "not-a-uuid", relativeMediaPath: "Media/Visuals/not-a-uuid.mp4").validate(projectDuration: 2000)
    }

    // Invalid ranges, volume, fitMode, origin.
    #expect(throws: MediaFailure.self) { try makeClip(mediaDurationMs: 0).validate(projectDuration: 2000) }
    #expect(throws: MediaFailure.self) { try makeClip(sourceStartMs: -1).validate(projectDuration: 2000) }
    #expect(throws: MediaFailure.self) { try makeClip(sourceStartMs: 500, sourceEndMs: 500).validate(projectDuration: 2000) }
    #expect(throws: MediaFailure.self) { try makeClip(sourceEndMs: 1200).validate(projectDuration: 2000) }
    #expect(throws: MediaFailure.self) { try makeClip(timelineStartMs: -10).validate(projectDuration: 2000) }
    #expect(throws: MediaFailure.self) { try makeClip(timelineStartMs: 400, timelineEndMs: 400).validate(projectDuration: 2000) }
    #expect(throws: MediaFailure.self) { try makeClip(timelineEndMs: 2500).validate(projectDuration: 2000) }
    #expect(throws: MediaFailure.self) { try makeClip(volume: -0.1).validate(projectDuration: 2000) }
    #expect(throws: MediaFailure.self) { try makeClip(volume: 1.5).validate(projectDuration: 2000) }
    #expect(throws: MediaFailure.self) { try makeClip(volume: .nan).validate(projectDuration: 2000) }
    #expect(throws: MediaFailure.self) { try makeClip(fitMode: "stretch").validate(projectDuration: 2000) }
    #expect(throws: MediaFailure.self) { try makeClip(origin: "web").validate(projectDuration: 2000) }

    // H4: timeline span must not exceed source span.
    #expect(throws: MediaFailure.self) {
      try makeClip(mediaDurationMs: 1000, sourceStartMs: 0, sourceEndMs: 500,
                   timelineStartMs: 0, timelineEndMs: 600).validate(projectDuration: 2000)
    }
    try makeClip(mediaDurationMs: 1000, sourceStartMs: 100, sourceEndMs: 600,
                 timelineStartMs: 200, timelineEndMs: 700).validate(projectDuration: 2000)

    // H5: prompt and transcriptRef byte bounds.
    try makeClip(prompt: String(repeating: "p", count: VisualClip.maxPromptBytes)).validate(projectDuration: 2000)
    #expect(throws: MediaFailure.self) {
      try makeClip(prompt: String(repeating: "p", count: VisualClip.maxPromptBytes + 1)).validate(projectDuration: 2000)
    }
    try makeClip(transcriptRef: String(repeating: "r", count: VisualClip.maxTranscriptRefBytes)).validate(projectDuration: 2000)
    #expect(throws: MediaFailure.self) {
      try makeClip(transcriptRef: String(repeating: "r", count: VisualClip.maxTranscriptRefBytes + 1)).validate(projectDuration: 2000)
    }

    // EditState validation: nil/empty unchanged, touching clips OK, overlap/duplicate/>200 rejected.
    var edit = EditState()
    edit.ranges = [[0, 2000]]
    edit.visualClips = nil
    try edit.validate(2000)
    edit.visualClips = []
    try edit.validate(2000)

    let first = makeClip(id: UUID().uuidString, timelineStartMs: 0, timelineEndMs: 500)
    let second = makeClip(id: UUID().uuidString, timelineStartMs: 500, timelineEndMs: 1000)
    edit.visualClips = [second, first]
    try edit.validate(2000)

    let overlapping = makeClip(id: UUID().uuidString, timelineStartMs: 450, timelineEndMs: 900)
    edit.visualClips = [first, overlapping]
    #expect(throws: MediaFailure.self) { try edit.validate(2000) }

    let dup = makeClip(id: first.id, timelineStartMs: 1000, timelineEndMs: 1500)
    edit.visualClips = [first, dup]
    #expect(throws: MediaFailure.self) { try edit.validate(2000) }

    var tooMany: [VisualClip] = []
    for i in 0..<(VisualClip.maxCount + 1) {
      tooMany.append(makeClip(
        id: UUID().uuidString,
        mediaDurationMs: 10,
        sourceStartMs: 0,
        sourceEndMs: 10,
        timelineStartMs: Int64(i * 10),
        timelineEndMs: Int64(i * 10 + 10)
      ))
    }
    edit.visualClips = tooMany
    #expect(throws: MediaFailure.self) { try edit.validate(10_000) }

    // Round-trip through MovieProject.decode.
    var project = MovieProject(name: "Visual Test")
    project.status = "ready"
    project.duration = 2000
    project.edit.ranges = [[0, 2000]]
    project.edit.visualClips = [first, second]
    let decoded = try MovieProject.decode(JSONEncoder().encode(project))
    #expect(decoded.edit.visualClips == [first, second])
  }

  @Test func visualClipImportAndCameraOnlyCompositionExport() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)

    // Create a camera-only project with pure white camera frames (~1.2s).
    var input: CVPixelBuffer?
    CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &input)
    let cameraBuffer = try #require(input)
    CIContext().render(
      CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 180)),
      to: cameraBuffer
    )
    var layout = CanvasLayout()
    layout.screen.visible = false
    layout.camera = LayerStyle(x: 0, y: 0, width: 1920, height: 1080, radius: 0, fill: true)

    let storage = ProjectStorageService(base: base, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    let (created, folder) = try await storage.create(layout: layout, recordingMode: "camera_only")
    let start = FrameSynchronizer.now
    let writer = try VideoWriter(
      start: start,
      directory: folder.appendingPathComponent("Media"),
      cameraSize: CGSize(width: 320, height: 180),
      projectID: created.id,
      storage: storage,
      cameraOnly: true
    )
    for index in 0..<36 {
      let time = start + CMTime(value: Int64(index), timescale: 30)
      try writer.append(nil, webcam: cameraBuffer, at: time)
      try writer.append(silence(at: time), at: time)
      try await Task.sleep(for: .milliseconds(33))
    }
    let recorded = try await writer.finish()
    let movieURL = URL(fileURLWithPath: recorded.path)
    let originalSourceBytes = try Data(contentsOf: movieURL)

    // Generate two distinct H.264 MP4 visual clips (green with audio, blue without audio).
    let greenURL = base.appendingPathComponent("green.mp4")
    let blueURL = base.appendingPathComponent("blue.mp4")
    try await writeSolidMP4(to: greenURL, color: CIColor(red: 0, green: 1, blue: 0), durationSeconds: 0.6, includeAudio: true)
    try await writeSolidMP4(to: blueURL, color: CIColor(red: 0, green: 0, blue: 1), durationSeconds: 0.6, includeAudio: false)

    // Reject unsupported extension and symlink in validateVisualAsset.
    let txtURL = base.appendingPathComponent("bad.txt")
    try Data("nope".utf8).write(to: txtURL)
    do {
      _ = try await storage.validateVisualAsset(at: txtURL)
      Issue.record("Expected unsupported extension to fail")
    } catch is MediaFailure {}
    let symlinkURL = base.appendingPathComponent("link.mp4")
    try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: greenURL)
    do {
      _ = try await storage.validateVisualAsset(at: symlinkURL)
      Issue.record("Expected symlink visual asset to fail")
    } catch is MediaFailure {}

    // Import both clips and ensure Media/sources.mov is untouched.
    var greenClip = try await storage.importVisualClip(created.id, from: greenURL, origin: "imported")
    var blueClip = try await storage.importVisualClip(created.id, from: blueURL, origin: "ai_generated", label: "Blue B-roll")
    #expect(greenClip.muted && greenClip.volume == 0.0 && greenClip.origin == "imported")
    #expect(blueClip.label == "Blue B-roll" && blueClip.origin == "ai_generated")
    #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(greenClip.relativeMediaPath).path))
    #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(blueClip.relativeMediaPath).path))
    #expect(try Data(contentsOf: movieURL) == originalSourceBytes)

    // Duplicate copies Media/Visuals/.
    let duplicatedId = try await storage.manage(created.id, action: .duplicate, name: "")
    let duplicatedFolder = try await storage.location(duplicatedId)
    #expect(FileManager.default.fileExists(atPath: duplicatedFolder.appendingPathComponent(greenClip.relativeMediaPath).path))

    // Configure multi-clip timeline: green [0, 400], gap [400, 700], blue [700, 1000].
    greenClip.sourceStartMs = 0
    greenClip.sourceEndMs = 400
    greenClip.timelineStartMs = 0
    greenClip.timelineEndMs = 400
    greenClip.muted = false
    greenClip.volume = 0.5
    greenClip.fitMode = "fill"

    blueClip.sourceStartMs = 0
    blueClip.sourceEndMs = 300
    blueClip.timelineStartMs = 700
    blueClip.timelineEndMs = 1000
    blueClip.muted = true
    blueClip.volume = 0.0
    blueClip.fitMode = "fill"

    var project = try await storage.load(created.id).0
    project.edit.visualClips = [greenClip, blueClip]
    try await storage.save(project.id, edit: project.edit)

    let timeline = try await EditComposition.make(project, movieURL, projectFolder: folder)
    #expect(timeline.sources.contains(where: { $0.role == "visual" }))
    #expect(timeline.extraAudio.count == 1)

    func centerRGB(from image: CGImage) -> (r: UInt8, g: UInt8, b: UInt8) {
      var sample = [UInt8](repeating: 0, count: 4)
      CIContext().render(
        CIImage(cgImage: image),
        toBitmap: &sample,
        rowBytes: 4,
        bounds: CGRect(x: image.width / 2, y: image.height / 2, width: 1, height: 1),
        format: .RGBA8,
        colorSpace: VideoLayout.space
      )
      return (sample[0], sample[1], sample[2])
    }

    // Export MP4 and check active visual clips + camera gap fallback (no black frame!).
    let mp4URL = base.appendingPathComponent("visual_overlay.mp4")
    let options = ExportOptions(height: 720, fps: 30, hevc: false, mbps: 4)
    try await MovieExport().write(timeline, edit: project.edit, options: options, to: mp4URL)
    let exported = AVURLAsset(url: mp4URL)
    #expect(try await exported.load(.isPlayable))
    #expect(abs(try await exported.load(.duration).seconds - timeline.duration.seconds) < 0.15)
    #expect(try await !exported.loadTracks(withMediaType: .audio).isEmpty)

    let generator = AVAssetImageGenerator(asset: exported)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero

    let frameGreen = centerRGB(from: try await generator.image(at: CMTime(value: 200, timescale: 1000)).image)
    let frameGap = centerRGB(from: try await generator.image(at: CMTime(value: 550, timescale: 1000)).image)
    let frameBlue = centerRGB(from: try await generator.image(at: CMTime(value: 850, timescale: 1000)).image)

    #expect(frameGreen.g > 180 && frameGreen.r < 80 && frameGreen.b < 80)
    #expect(frameGap.r > 200 && frameGap.g > 200 && frameGap.b > 200)
    #expect(frameBlue.b > 180 && frameBlue.r < 80 && frameBlue.g < 80)

    // Verify original recording still intact after export.
    #expect(try Data(contentsOf: movieURL) == originalSourceBytes)
  }

  @Test func editCompositionClampsAdjacentVisualSlicesAndPreservesSplitLayout() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)

    var input: CVPixelBuffer?
    CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &input)
    let cameraBuffer = try #require(input)
    CIContext().render(
      CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 180)),
      to: cameraBuffer
    )

    // Camera + Visual Slot (AI) split preset (not full-frame camera).
    var layout = CanvasLayout()
    layout.color = "0D1721"
    layout.screen = LayerStyle(x: 24, y: 24, width: 1380, height: 1032, radius: 32, fill: false, visible: true)
    layout.camera = LayerStyle(x: 1424, y: 24, width: 472, height: 1032, radius: 32, fill: true, visible: true)

    let storage = ProjectStorageService(base: base, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    let (created, folder) = try await storage.create(layout: layout, recordingMode: "camera_only")
    let start = FrameSynchronizer.now
    let writer = try VideoWriter(
      start: start,
      directory: folder.appendingPathComponent("Media"),
      cameraSize: CGSize(width: 320, height: 180),
      projectID: created.id,
      storage: storage,
      cameraOnly: true
    )
    for index in 0..<36 {
      let time = start + CMTime(value: Int64(index), timescale: 30)
      try writer.append(nil, webcam: cameraBuffer, at: time)
      try writer.append(silence(at: time), at: time)
      try await Task.sleep(for: .milliseconds(33))
    }
    let recorded = try await writer.finish()
    let movieURL = URL(fileURLWithPath: recorded.path)

    let greenURL = base.appendingPathComponent("green.mp4")
    let blueURL = base.appendingPathComponent("blue.mp4")
    try await writeSolidMP4(to: greenURL, color: CIColor(red: 0, green: 1, blue: 0), durationSeconds: 0.6, includeAudio: true)
    try await writeSolidMP4(to: blueURL, color: CIColor(red: 0, green: 0, blue: 1), durationSeconds: 0.6, includeAudio: true)

    var firstClip = try await storage.importVisualClip(created.id, from: greenURL, origin: "imported")
    var secondClip = try await storage.importVisualClip(created.id, from: blueURL, origin: "imported")

    // H3: adjacent clips meeting on a rounding boundary (333 ms rounds to 10/30s = 333.333 ms).
    firstClip.sourceStartMs = 0
    firstClip.sourceEndMs = 333
    firstClip.timelineStartMs = 0
    firstClip.timelineEndMs = 333

    secondClip.sourceStartMs = 0
    secondClip.sourceEndMs = 333
    secondClip.timelineStartMs = 333
    secondClip.timelineEndMs = 666

    var project = try await storage.load(created.id).0
    project.edit.visualClips = [firstClip, secondClip]
    let timeline = try await EditComposition.make(project, movieURL, projectFolder: folder)
    #expect(timeline.visualSegments.count == 2)
    #expect(timeline.visualSegments[1].range.start >= timeline.visualSegments[0].range.end)
    let visualTrack = try #require(timeline.sources.first(where: { $0.role == "visual" }))
    let composedVisual = try #require(timeline.asset.track(withTrackID: visualTrack.id))
    let composedEnd = try await composedVisual.load(.timeRange).end
    #expect(abs(composedEnd.seconds - timeline.visualSegments[1].range.end.seconds) < 0.04)
    #expect(composedEnd.seconds <= timeline.duration.seconds + 0.04)

    // M1: during gap [666, duration], split camera stays in its right slot and visual slot shows canvas color.
    let mp4URL = base.appendingPathComponent("split_gap.mp4")
    try await MovieExport().write(
      timeline,
      edit: project.edit,
      options: ExportOptions(height: 720, fps: 30, hevc: false, mbps: 4),
      to: mp4URL
    )
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: mp4URL))
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    let gapImage = try await generator.image(at: CMTime(value: 850, timescale: 1000)).image
    func rgbAt(_ x: Int, _ y: Int) -> (r: UInt8, g: UInt8, b: UInt8) {
      var sample = [UInt8](repeating: 0, count: 4)
      CIContext().render(
        CIImage(cgImage: gapImage),
        toBitmap: &sample,
        rowBytes: 4,
        bounds: CGRect(x: x, y: y, width: 1, height: 1),
        format: .RGBA8,
        colorSpace: VideoLayout.space
      )
      return (sample[0], sample[1], sample[2])
    }
    // Left visual slot (center ~ x=400, y=360 on 1280x720) should be dark navy (#0D1721), not white camera.
    let visualSlotPixel = rgbAt(400, 360)
    // Right camera slot (center ~ x=1100, y=360 on 1280x720) should be white camera.
    let cameraSlotPixel = rgbAt(1100, 360)
    #expect(visualSlotPixel.r < 60 && visualSlotPixel.g < 60 && visualSlotPixel.b < 80)
    #expect(cameraSlotPixel.r > 200 && cameraSlotPixel.g > 200 && cameraSlotPixel.b > 200)
  }

  @Test func visualChunkedUploadLifecycle() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)

    var input: CVPixelBuffer?
    CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &input)
    let cameraBuffer = try #require(input)
    CIContext().render(
      CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 180)),
      to: cameraBuffer
    )
    var layout = CanvasLayout()
    layout.screen.visible = false
    layout.camera = LayerStyle(x: 0, y: 0, width: 1920, height: 1080, radius: 0, fill: true)

    let storage = ProjectStorageService(base: base, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    let (created, folder) = try await storage.create(layout: layout, recordingMode: "camera_only")
    let start = FrameSynchronizer.now
    let writer = try VideoWriter(
      start: start,
      directory: folder.appendingPathComponent("Media"),
      cameraSize: CGSize(width: 320, height: 180),
      projectID: created.id,
      storage: storage,
      cameraOnly: true
    )
    for index in 0..<24 {
      let time = start + CMTime(value: Int64(index), timescale: 30)
      try writer.append(nil, webcam: cameraBuffer, at: time)
      try writer.append(silence(at: time), at: time)
      try await Task.sleep(for: .milliseconds(33))
    }
    let recorded = try await writer.finish()
    let movieURL = URL(fileURLWithPath: recorded.path)
    let originalSourceBytes = try Data(contentsOf: movieURL)

    let uploads = VisualUploadService(storage: storage)
    let fm = FileManager.default
    let uploadsDir = folder.appendingPathComponent("Cache/Uploads")
    let visualsDir = folder.appendingPathComponent("Media/Visuals")

    func directoryEntries(_ dir: URL) -> [String] {
      (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
    }

    // 1. Happy path: generate a solid MP4 and stream in chunks <= 64 KB.
    let mp4URL = base.appendingPathComponent("upload_source.mp4")
    try await writeSolidMP4(to: mp4URL, color: CIColor(red: 0, green: 1, blue: 0), durationSeconds: 0.6, includeAudio: false)
    let mp4Data = try Data(contentsOf: mp4URL)
    let expectedBytes = Int64(mp4Data.count)
    #expect(expectedBytes > 0 && expectedBytes <= VisualUploadService.maxUploadBytes)

    let uploadId = try await uploads.begin(
      projectId: created.id,
      mimeType: "video/mp4",
      expectedBytes: expectedBytes,
      label: "Streamed B-roll"
    )
    let chunkSize = min(VisualUploadService.maxChunkBytes, max(1, mp4Data.count / 3))
    var offset = 0
    while offset < mp4Data.count {
      let end = min(mp4Data.count, offset + chunkSize)
      let chunk = mp4Data.subdata(in: offset..<end)
      let written = try await uploads.append(uploadId: uploadId, offset: Int64(offset), data: chunk)
      #expect(written == Int64(end))
      offset = end
    }

    // M2: mismatched expectedProjectId is rejected without dropping the active session.
    do {
      _ = try await uploads.commit(
        uploadId: uploadId,
        origin: "ai_generated",
        prompt: "green frame",
        transcriptRef: "seg-1",
        expectedProjectId: UUID().uuidString
      )
      Issue.record("Expected mismatched project id to fail")
    } catch is MediaFailure {}

    let clip = try await uploads.commit(
      uploadId: uploadId,
      origin: "ai_generated",
      prompt: "green frame",
      transcriptRef: "seg-1",
      expectedProjectId: created.id
    )
    let project = try await storage.load(created.id).0
    try clip.validate(projectDuration: project.duration)
    #expect(clip.label == "Streamed B-roll")
    #expect(clip.origin == "ai_generated")
    #expect(clip.muted && clip.volume == 0.0 && clip.fitMode == "fit")
    #expect(clip.timelineStartMs == 0 && clip.timelineEndMs == min(clip.mediaDurationMs, project.duration))
    #expect(clip.relativeMediaPath == "Media/Visuals/\(clip.id).mp4")
    #expect(fm.fileExists(atPath: folder.appendingPathComponent(clip.relativeMediaPath).path))
    #expect(directoryEntries(uploadsDir).isEmpty)
    #expect(try Data(contentsOf: movieURL) == originalSourceBytes)

    // 2. Reject invalid MIME and expectedBytes > 50 MB.
    do {
      _ = try await uploads.begin(projectId: created.id, mimeType: "video/webm", expectedBytes: 100, label: nil)
      Issue.record("Expected invalid MIME type to fail")
    } catch is MediaFailure {}
    do {
      _ = try await uploads.begin(
        projectId: created.id,
        mimeType: "video/mp4",
        expectedBytes: VisualUploadService.maxUploadBytes + 1,
        label: nil
      )
      Issue.record("Expected oversized upload to fail")
    } catch is MediaFailure {}

    // 3. Reject chunk > 64 KB and offset mismatch.
    let guardId = try await uploads.begin(projectId: created.id, mimeType: "video/mp4", expectedBytes: 100_000, label: nil)
    do {
      let oversizedChunk = Data(repeating: 0xAA, count: VisualUploadService.maxChunkBytes + 1)
      _ = try await uploads.append(uploadId: guardId, offset: 0, data: oversizedChunk)
      Issue.record("Expected chunk > 64 KB to fail")
    } catch is MediaFailure {}
    do {
      _ = try await uploads.append(uploadId: guardId, offset: 10, data: Data(repeating: 0xBB, count: 16))
      Issue.record("Expected offset mismatch to fail")
    } catch is MediaFailure {}

    // 4. Abort deletes staging file cleanly.
    #expect(!directoryEntries(uploadsDir).isEmpty)
    await uploads.abort(uploadId: guardId)
    #expect(directoryEntries(uploadsDir).isEmpty)

    // 5. Reject garbage non-video bytes on commit without leaving files in Visuals or Uploads.
    let visualsBefore = Set(directoryEntries(visualsDir))
    let garbage = Data(repeating: 0x5A, count: 2048)
    let garbageId = try await uploads.begin(projectId: created.id, mimeType: "video/mp4", expectedBytes: Int64(garbage.count), label: "Garbage")
    _ = try await uploads.append(uploadId: garbageId, offset: 0, data: garbage)
    do {
      _ = try await uploads.commit(uploadId: garbageId, origin: "imported", prompt: nil, transcriptRef: nil)
      Issue.record("Expected garbage non-video upload to fail on commit")
    } catch is MediaFailure {}
    #expect(Set(directoryEntries(visualsDir)) == visualsBefore)
    #expect(directoryEntries(uploadsDir).isEmpty)
    #expect(try Data(contentsOf: movieURL) == originalSourceBytes)
  }

  @MainActor private func verifyPlayer(_ url: URL) async throws {
    let factory = PlayerFactory()
    factory.url = url
    let view = try #require(factory.create(withViewIdentifier: 1, arguments: nil) as? AVPlayerView)
    let player = try #require(view.player)
    for _ in 0..<60 {
      if player.currentTime().seconds > 0.02 { break }
      try await Task.sleep(for: .milliseconds(50))
    }
    #expect(player.currentItem?.status == .readyToPlay)
    #expect(player.currentTime().seconds > 0.02)
    try factory.control(.toggle)
    try factory.control(.replay)
    factory.clear()
    #expect(view.player == nil)
  }
}

private final class TestRegistry: NSObject, FlutterTextureRegistry {
  var updates = 0
  var removed = false
  func register(_ texture: FlutterTexture) -> Int64 { 42 }
  func textureFrameAvailable(_ textureId: Int64) { updates += 1 }
  func unregisterTexture(_ textureId: Int64) { removed = true }
}
