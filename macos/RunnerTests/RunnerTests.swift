import AVKit
import FlutterMacOS
import CoreImage
import Testing
@testable import FrameCast

struct RunnerTests {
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
    project.version = 99
    #expect(throws: MediaFailure.self) { try MovieProject.decode(JSONEncoder().encode(project)) }
    #expect(CanvasLayout().size(shortSide: 720) == CGSize(width: 1280, height: 720))
    var portrait = CanvasLayout()
    portrait.width = 1080
    portrait.height = 1920
    #expect(portrait.size(shortSide: 1080) == CGSize(width: 1080, height: 1920))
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
