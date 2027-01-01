import AVKit
import FlutterMacOS
import CoreImage
import CryptoKit
import Testing
import VideoToolbox
import XCTest
import os
@testable import RECedit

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
    #expect(k0.hasSuffix("|v2"))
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

  private func silence(at time: CMTime, tone: Bool = false) throws -> CMSampleBuffer {
    let format = try #require(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 44100,
                                            channels: 1, interleaved: true))
    let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1470))
    pcm.frameLength = 1470
    memset(pcm.int16ChannelData![0], 0, 2940)
    if tone {
      // Ten whole waves, so buffers join without a click.
      for n in 0..<1470 { pcm.int16ChannelData![0][n] = Int16(10000 * sin(Double(n) * 20 * .pi / 1470)) }
    }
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

  /// Phone frames arrive 0.3 seconds late and stop for the last 4 seconds. The movie must be
  /// complete, and the picture must change at the moment it was captured.
  @Test @MainActor func latePhoneFramesKeepTheirCaptureTime() async throws {
    func image(_ color: CIColor) throws -> CVPixelBuffer {
      var raw: CVPixelBuffer?
      CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &raw)
      let buffer = try #require(raw)
      CIContext().render(CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 180)), to: buffer)
      return buffer
    }
    let black = try image(.black), white = try image(.white)
    let frames = try FrameSynchronizer(cameraDelay: 15)
    let failure = OSAllocatedUnfairLock<String?>(initialState: nil)
    frames.run(texture: PreviewTexture(TestRegistry())) { event in
      if case .failure(let text) = event { failure.withLock { $0 = text } }
      if case .disconnected(let text) = event { failure.withLock { $0 = text } }
    }
    let started = FrameSynchronizer.now
    let change = started + CMTime(seconds: 2, preferredTimescale: 600)
    let feeder = Task.detached {
      while !Task.isCancelled {
        let now = FrameSynchronizer.now
        frames.video(black, at: now, camera: false)
        if let sample = try? self.silence(at: now) { frames.audio(sample, at: now) }
        let captured = now - CMTime(seconds: 0.3, preferredTimescale: 600)
        if (now - started).seconds < 3 {
          frames.video(captured < change ? black : white, at: captured, camera: true)
        }
        try? await Task.sleep(for: .milliseconds(33))
      }
    }
    try await Task.sleep(for: .seconds(1))
    let start = FrameSynchronizer.now
    try await frames.record {
      try VideoWriter(start: start, directory: FileManager.default.temporaryDirectory,
                      screenSize: CGSize(width: 320, height: 180), cameraSize: CGSize(width: 320, height: 180),
                      cameraFollows: true)
    }
    try await Task.sleep(for: .seconds(4))
    frames.phoneLeft("Phone disconnected")
    try await Task.sleep(for: .seconds(2))
    let writer = await frames.stop()
    feeder.cancel()
    #expect(failure.withLock { $0 } == nil)
    let movie = try await #require(writer).finish()
    let url = URL(fileURLWithPath: movie.path)
    defer { try? FileManager.default.removeItem(at: url) }

    let asset = AVURLAsset(url: url)
    let tracks = try await asset.loadTracks(withMediaType: .video)
    #expect(tracks.count == 2)
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: tracks[1], outputSettings: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    ])
    reader.add(output)
    reader.startReading()
    var times: [Double] = []
    var firstWhite: Double?
    while let sample = output.copyNextSampleBuffer() {
      guard let picture = sample.imageBuffer else { continue }
      times.append(sample.presentationTimeStamp.seconds)
      CVPixelBufferLockBaseAddress(picture, .readOnly)
      let value = CVPixelBufferGetBaseAddress(picture)!.assumingMemoryBound(to: UInt8.self)[640]
      CVPixelBufferUnlockBaseAddress(picture, .readOnly)
      if value > 128, firstWhite == nil { firstWhite = times.last }
    }
    #expect(times.first == 0)
    #expect(times.count > 170)
    // The end is written in one burst when recording stops, and none of it may be lost.
    #expect(try #require(times.last) > 5.95)
    #expect(zip(times, times.dropFirst()).allSatisfy { $1 - $0 < 0.12 })
    #expect(abs(try #require(firstWhite) - (change - start).seconds) < 0.07)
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

  /// Runs on a copy, so the caller's project keeps its clips.
  @MainActor private func verifyEmptiedProject(_ source: String, _ storage: ProjectStorageService) async throws {
    let id = try await storage.manage(source, action: .duplicate, name: "")
    let (full, url) = try await storage.load(id)
    let folder = try await storage.location(id)
    #expect(full.sourcesAdopted && !full.assets.isEmpty && !full.clips.isEmpty)

    // Clips only first, then the assets too.
    for keepsAssets in [true, false] {
      let assets = keepsAssets ? full.assets : []
      let (current, _) = try await storage.load(id)
      let session = EditorSession(current, url: url,
        timeline: try await EditComposition.make(current, url, projectFolder: folder),
        registry: TestRegistry(), storage: storage, projectFolder: folder)
      try await session.apply(EditPayload(edit: current.edit, assets: assets, clips: [], tracks: nil, groups: [], assetFolders: nil), number: 1)
      try await session.flush()
      session.close()

      let (reopened, _) = try await storage.load(id)
      #expect(reopened.clips.isEmpty && reopened.assets == assets)
      #expect(reopened.editedDuration == 0)
      #expect(try reopened.jsonString().contains("\"sourcesAdopted\":true"))
      let timeline = try await EditComposition.make(reopened, url, projectFolder: folder)
      #expect(timeline.isEmpty && timeline.hasNoVideoTracks && timeline.duration == .zero)
      #expect(try await MediaCache(storage: storage).waveform(id).isEmpty)
    }

    // Neither a layout save nor Recover brings the recording back.
    var edit = full.edit
    edit.layout.color = "445566"
    try await storage.save(id, edit: edit)
    let recovered = try await storage.finalize(id)
    #expect(recovered.assets.isEmpty && recovered.clips.isEmpty && recovered.editedDuration == 0)
    #expect(FileManager.default.fileExists(atPath: url.path))

    // Putting the clips back plays the original recording again.
    let session = EditorSession(recovered, url: url,
      timeline: try await EditComposition.make(recovered, url, projectFolder: folder),
      registry: TestRegistry(), storage: storage, projectFolder: folder)
    defer { session.close() }
    try await session.apply(EditPayload(edit: edit, assets: full.assets, clips: full.clips, tracks: full.tracks, groups: full.groups, assetFolders: nil), number: 1)
    #expect(!session.timeline.hasNoVideoTracks)
    #expect(session.project.editedDuration == full.editedDuration)
  }

  private func verifyProject(_ source: URL) async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let storage = ProjectStorageService(base: base, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    let (project, folder) = try await storage.create(layout: .init())
    let url = folder.appendingPathComponent(project.media)
    try FileManager.default.copyItem(at: source, to: url)
    let takeDirectory = folder.appendingPathComponent("Media/test-take")
    try await storage.splitRecordedTake(master: url, directory: takeDirectory)
    for (filename, expectedWidth) in [("screen.mov", 1920), ("webcam.mov", 320)] {
      let separated = AVURLAsset(url: takeDirectory.appendingPathComponent(filename))
      let tracks = try await separated.loadTracks(withMediaType: .video)
      #expect(tracks.count == 1)
      let first = try #require(tracks.first)
      let size = try await first.load(.naturalSize)
      #expect(Int(size.width) == expectedWidth)
      let audio = try await separated.loadTracks(withMediaType: .audio)
      #expect(audio.count == (filename == "screen.mov" ? 1 : 0))
    }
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
    try await verifyEmptiedProject(reopened.id, storage)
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
    var trimmedEdit = restored.edit
    trimmedEdit.ranges = [[50,200],[300,550]]
    trimmed.setEditWithoutClips(trimmedEdit)
    let flat = try await EditComposition.make(trimmed,flatSource)
    let second = base.appendingPathComponent("flattened.mp4")
    // Instagram reads the index first.
    let indexed = MovieExport()
    indexed.indexFirst = true
    try await indexed.write(flat,edit: trimmed.edit,options: settings,to: second)
    let bytes = try Data(contentsOf: second)
    let index = try #require(bytes.range(of: Data("moov".utf8)))
    let pictures = try #require(bytes.range(of: Data("mdat".utf8)))
    #expect(index.lowerBound < pictures.lowerBound)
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
    #expect(migrated.version == 3)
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
                             includeAudio: Bool = false, tone: Bool = false) async throws {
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
    // Each input can wait for the other, so feed whichever is ready.
    let audioChunks = audioInput == nil ? 0 : max(1, Int((durationSeconds * 30).rounded()))
    var (frame, chunk) = (0, 0)
    while frame < frameCount || chunk < audioChunks {
      guard writer.status == .writing else { throw writer.error ?? MediaFailure("Test MP4 writer stopped.") }
      var advanced = false
      if frame < frameCount, videoInput.isReadyForMoreMediaData {
        let pts = CMTime(value: Int64(frame), timescale: CMTimeScale(fps))
        #expect(adaptor.append(pixelBuffer, withPresentationTime: pts))
        frame += 1
        advanced = true
        if frame == frameCount { videoInput.markAsFinished() }
      }
      if chunk < audioChunks, let audioInput, audioInput.isReadyForMoreMediaData {
        #expect(audioInput.append(try silence(at: CMTime(value: Int64(chunk), timescale: 30), tone: tone)))
        chunk += 1
        advanced = true
        if chunk == audioChunks { audioInput.markAsFinished() }
      }
      if !advanced { try await Task.sleep(for: .milliseconds(2)) }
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
    var overlayEdit = project.edit
    overlayEdit.visualClips = [greenClip, blueClip]
    try await storage.save(project.id, edit: overlayEdit)
    project = try await storage.load(created.id).0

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
    var overlayEdit = project.edit
    overlayEdit.visualClips = [firstClip, secondClip]
    project.setEditWithoutClips(overlayEdit)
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

  @Test func multiAssetCompositionOverlapGapPlaceholderAndAudioMix() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let storage = ProjectStorageService(base: base, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    let (created, folder) = try await storage.createEmptyProject(name: "Multi-Asset Timeline")

    // Two heterogeneous assets: 640x360@24fps green with audio, 320x180@30fps blue muted.
    let greenURL = base.appendingPathComponent("green_24.mp4")
    let blueURL = base.appendingPathComponent("blue_30.mp4")
    try await writeSolidMP4(
      to: greenURL,
      color: CIColor(red: 0, green: 1, blue: 0),
      durationSeconds: 0.75,
      fps: 24,
      size: CGSize(width: 640, height: 360),
      includeAudio: true
    )
    try await writeSolidMP4(
      to: blueURL,
      color: CIColor(red: 0, green: 0, blue: 1),
      durationSeconds: 0.6,
      fps: 30,
      size: CGSize(width: 320, height: 180),
      includeAudio: true
    )

    let greenAsset = try await storage.importAsset(created.id, from: greenURL, origin: "imported", label: "Green 24fps")
    let blueAsset = try await storage.importAsset(created.id, from: blueURL, origin: "ai_generated", label: "Blue Overlay")
    let placeholderAsset = try await storage.createAiPlaceholder(
      created.id,
      label: "Hero Diagram Slot",
      durationMs: 400,
      width: 1920,
      height: 1080,
      prompt: "Architecture overview"
    )

    // Verify MediaCache.assetThumbnail returns nil for placeholder and JPEG path for real asset.
    let cache = MediaCache(storage: storage)
    let placeholderThumb = try await cache.assetThumbnail(projectId: created.id, assetId: placeholderAsset.id, timeMs: 0)
    #expect(placeholderThumb == nil)
    let greenThumb = try #require(try await cache.assetThumbnail(projectId: created.id, assetId: greenAsset.id, timeMs: 0))
    #expect(FileManager.default.fileExists(atPath: greenThumb))

    var project = try await storage.load(created.id).0
    project.edit.layout.color = "0D1721"
    project.edit.layout.screen = LayerStyle(x: 0, y: 0, width: 1920, height: 1080, radius: 0, fill: true, visible: true)
    project.edit.layout.camera = LayerStyle(x: 1400, y: 700, width: 400, height: 300, radius: 0, fill: true, visible: true)
    project.edit.volume = 1.0
    project.edit.muted = false

    // Timeline layout:
    //   [0, 500]    screen: greenAsset (unmuted, vol 0.7)
    //   [250, 500]  overlay: blueAsset (muted, vol 0.0, layerOverride bottom-left corner)
    //   [500, 800]  GAP (dark navy canvas background)
    //   [800, 1200] overlay: placeholderAsset (AI Clip Slot card)
    let overlayTrack = TimelineTrack(id: UUID().uuidString, kind: "video", name: "Overlay")
    let screenTrack = TimelineTrack(id: UUID().uuidString, kind: "video", name: "Screen",
                                    frame: project.edit.layout.screen)
    project.tracks = [overlayTrack, screenTrack]
    project.clips = [
      TimelineClip(
        id: UUID().uuidString,
        assetId: greenAsset.id,
        trackId: screenTrack.id,
        sourceRole: "screen",
        sourceStartMs: 0,
        sourceEndMs: 500,
        timelineStartMs: 0,
        timelineEndMs: 500,
        label: "Green Base",
        groupId: nil,
        muted: false,
        volume: 0.7,
        fitMode: "fill",
        layerOverride: nil,
        placeholder: false
      ),
      TimelineClip(
        id: UUID().uuidString,
        assetId: blueAsset.id,
        trackId: overlayTrack.id,
        sourceRole: "video",
        sourceStartMs: 0,
        sourceEndMs: 250,
        timelineStartMs: 250,
        timelineEndMs: 500,
        label: "Blue Pip",
        groupId: nil,
        muted: true,
        volume: 0.0,
        fitMode: "fill",
        layerOverride: LayerStyle(x: 0, y: 0, width: 480, height: 270, radius: 0, fill: true, visible: true),
        placeholder: false
      ),
      TimelineClip(
        id: UUID().uuidString,
        assetId: placeholderAsset.id,
        trackId: overlayTrack.id,
        sourceRole: "video",
        sourceStartMs: 0,
        sourceEndMs: 400,
        timelineStartMs: 800,
        timelineEndMs: 1200,
        label: "Hero Diagram Slot",
        groupId: nil,
        muted: true,
        volume: 0.0,
        fitMode: "fit",
        layerOverride: nil,
        placeholder: true
      ),
    ]
    try await storage.saveProject(project, id: project.id)
    let saved = try ProjectStorageService.read(folder)

    let timeline = try await EditComposition.make(saved, folder, projectFolder: folder)
    #expect(timeline.isMultiAsset && !timeline.isEmpty)
    #expect(abs(timeline.duration.seconds - 1.2) < 0.05)
    #expect(timeline.sources.count == 2) // 2 packed tracks for concurrent screen + overlay
    #expect(timeline.audioTracks.count == 1) // Only greenAsset unmuted; blueAsset muted
    let audioMix = try #require(timeline.mix(saved.edit))
    #expect(audioMix.inputParameters.count == 1)

    let videoComp = timeline.video(saved.edit.layout, height: 720, fps: 30)
    let generator = AVAssetImageGenerator(asset: timeline.asset)
    generator.videoComposition = videoComp
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero

    func rgbAt(_ image: CGImage, x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8) {
      var sample = [UInt8](repeating: 0, count: 4)
      CIContext().render(
        CIImage(cgImage: image),
        toBitmap: &sample,
        rowBytes: 4,
        bounds: CGRect(x: x, y: y, width: 1, height: 1),
        format: .RGBA8,
        colorSpace: VideoLayout.space
      )
      return (sample[0], sample[1], sample[2])
    }

    // t=100ms: solid green screen base
    let greenImg = try await generator.image(at: CMTime(value: 100, timescale: 1000)).image
    let gCenter = rgbAt(greenImg, x: greenImg.width / 2, y: greenImg.height / 2)
    #expect(gCenter.g > 180 && gCenter.r < 80 && gCenter.b < 80)

    // t=350ms: green base + blue overlay at top-left (CIImage bottom-left y = height - 100)
    let overlapImg = try await generator.image(at: CMTime(value: 350, timescale: 1000)).image
    let topLeft = rgbAt(overlapImg, x: 100, y: overlapImg.height - 80)
    let rightSide = rgbAt(overlapImg, x: overlapImg.width - 100, y: overlapImg.height / 2)
    #expect(topLeft.b > 180 && topLeft.r < 80)
    #expect(rightSide.g > 180 && rightSide.r < 80)

    // t=650ms: timeline gap -> canvas #0D1721
    let gapImg = try await generator.image(at: CMTime(value: 650, timescale: 1000)).image
    let gapPx = rgbAt(gapImg, x: gapImg.width / 2, y: gapImg.height / 2)
    #expect(gapPx.r < 40 && gapPx.g < 45 && gapPx.b < 60)

    // t=950ms: AI placeholder card (slate card lighter than navy canvas)
    let slotImg = try await generator.image(at: CMTime(value: 950, timescale: 1000)).image
    #expect(slotImg.width == 1280 && slotImg.height == 720)

    // Export multi-asset composition to MP4 and verify playable + AAC audio.
    let mp4URL = base.appendingPathComponent("multi_asset.mp4")
    try await MovieExport().write(
      timeline,
      edit: saved.edit,
      options: ExportOptions(height: 720, fps: 30, hevc: false, mbps: 4),
      to: mp4URL
    )
    let exported = AVURLAsset(url: mp4URL)
    #expect(try await exported.load(.isPlayable))
    #expect(abs(try await exported.load(.duration).seconds - timeline.duration.seconds) < 0.15)
    #expect(try await !exported.loadTracks(withMediaType: .audio).isEmpty)

    // A long gap with sound on both sides. The encoder must neither run out of
    // room nor wait for audio that never comes.
    var spaced = saved
    var late = try #require(spaced.clips.first { $0.sourceRole == "screen" })
    late.id = UUID().uuidString
    late.timelineStartMs = 8_500
    late.timelineEndMs = 9_000
    spaced.clips = spaced.clips.filter { !$0.placeholder } + [late]
    let wide = try await EditComposition.make(spaced, folder, projectFolder: folder)
    let wideURL = base.appendingPathComponent("long_gap.mp4")
    let job = MovieExport()
    let stop = Task { try await Task.sleep(for: .seconds(30)); job.cancel() }
    try await job.write(wide, edit: spaced.edit,
                        options: ExportOptions(height: 720, fps: 30, hevc: false, mbps: 4), to: wideURL)
    stop.cancel()
    let seconds = try await AVURLAsset(url: wideURL).load(.duration).seconds
    #expect(abs(seconds - 9) < 0.15)
  }

  @Test @MainActor func emptyV2ProjectOpensAndRejectsEmptyExport() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let storage = ProjectStorageService(base: base, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    let (created, folder) = try await storage.createEmptyProject(name: "Empty V2")

    let timeline = try await EditComposition.make(created, folder, projectFolder: folder)
    #expect(timeline.isEmpty && timeline.hasNoVideoTracks)

    let registry = TestRegistry()
    let session = EditorSession(created, url: folder, timeline: timeline, registry: registry, storage: storage, projectFolder: folder)
    defer { session.close() }
    for _ in 0..<25 {
      if registry.updates > 0 { break }
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(registry.updates > 0)
    session.command(.playPause, 0)
    session.command(.seek, 0)
    let status = try #require(try JSONSerialization.jsonObject(with: Data(session.status().utf8)) as? [String: Any])
    #expect(status["isEmpty"] as? Bool == true)
    #expect(status["rendered"] as? Bool == true)

    // FrameSampler composite works on empty v2 project.
    let sampler = FrameSampler()
    let payloadJson = try created.edit.jsonString()
    let sampled = try await sampler.sample(created, url: folder, editJson: payloadJson,
      source: "composite", times: [0], width: 320, height: 180, png: true, quality: 1, measure: false)
    #expect(sampled.count == 1 && sampled[0].image.data.starts(with: [137, 80, 78, 71]))

    // MovieExport rejects empty timeline with clear message.
    let mp4URL = base.appendingPathComponent("empty.mp4")
    do {
      try await MovieExport().write(timeline, edit: created.edit,
        options: ExportOptions(height: 720, fps: 30, hevc: false, mbps: 4), to: mp4URL)
      Issue.record("Expected empty timeline export to fail")
    } catch let failure as MediaFailure {
      #expect(failure.errorDescription == "Add at least one clip to the timeline before exporting.")
    }
  }

  @Test func commitAsAssetOnEmptyProjectAndReplacePlaceholder() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let storage = ProjectStorageService(base: base, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    let (created, folder) = try await storage.createEmptyProject(name: "Upload Asset Test")

    let placeholder = try await storage.createAiPlaceholder(
      created.id, label: "AI Intro", durationMs: 1000, width: 1280, height: 720, prompt: "Intro"
    )
    let clipId = UUID().uuidString
    var withPlaceholder = try await storage.load(created.id).0
    let mainTrack = TimelineTrack(id: UUID().uuidString, kind: "video", name: "Main")
    withPlaceholder.tracks = [mainTrack]
    withPlaceholder.clips = [
      TimelineClip(
        id: clipId,
        assetId: placeholder.id,
        trackId: mainTrack.id,
        sourceRole: "video",
        sourceStartMs: 0,
        sourceEndMs: 1000,
        timelineStartMs: 0,
        timelineEndMs: 1000,
        label: "AI Intro",
        groupId: nil,
        muted: true,
        volume: 0,
        fitMode: "fit",
        layerOverride: nil,
        placeholder: true
      )
    ]
    try await storage.saveProject(withPlaceholder, id: created.id)

    // Placeholder-only timeline exports cleanly without video tracks.
    let slotTimeline = try await EditComposition.make(withPlaceholder, folder, projectFolder: folder)
    #expect(!slotTimeline.isEmpty && slotTimeline.hasNoVideoTracks)
    let slotMP4 = base.appendingPathComponent("placeholder_only.mp4")
    try await MovieExport().write(slotTimeline, edit: withPlaceholder.edit,
      options: ExportOptions(height: 720, fps: 30, hevc: false, mbps: 4), to: slotMP4)
    #expect(try await AVURLAsset(url: slotMP4).load(.isPlayable))

    // Upload a real 0.5s green MP4 and replace the placeholder clip.
    let greenURL = base.appendingPathComponent("generated.mp4")
    try await writeSolidMP4(to: greenURL, color: CIColor(red: 0, green: 1, blue: 0), durationSeconds: 0.5, includeAudio: false)
    let data = try Data(contentsOf: greenURL)
    let uploads = VisualUploadService(storage: storage)
    let uploadId = try await uploads.begin(
      projectId: created.id,
      mimeType: "video/mp4",
      expectedBytes: Int64(data.count),
      label: "Generated Intro"
    )
    let chunkSize = min(VisualUploadService.maxChunkBytes, max(1, data.count / 2))
    var offset = 0
    while offset < data.count {
      let end = min(data.count, offset + chunkSize)
      _ = try await uploads.append(uploadId: uploadId, offset: Int64(offset), data: data.subdata(in: offset..<end))
      offset = end
    }
    let result = try await uploads.commitAsAsset(
      uploadId: uploadId,
      origin: "ai_generated",
      prompt: "Green generated intro",
      scriptBeatRef: "beat-1",
      transcriptRef: nil,
      replaceClipId: clipId,
      expectedProjectId: created.id
    )
    #expect(result.asset.kind == "ai_video")
    #expect(result.asset.relativeMediaPath == "Media/Assets/\(result.asset.id).mp4")
    #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(result.asset.relativeMediaPath!).path))
    let replaced = try #require(result.replacedClip)
    #expect(!replaced.placeholder)
    #expect(replaced.assetId == result.asset.id)
    #expect(replaced.timelineEndMs <= result.asset.mediaDurationMs)

    let persisted = try ProjectStorageService.read(folder)
    #expect(persisted.clips.first?.placeholder == false)
    #expect(persisted.clips.first?.assetId == result.asset.id)
  }

  @Test func screenOnlyInProjectVideoWriter() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let storage = ProjectStorageService(base: base, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    let (created, folder) = try await storage.createEmptyProject(name: "In-Project Screen Record")
    let assetsDir = folder.appendingPathComponent("Media/Assets")
    let assetId = UUID().uuidString

    var raw: CVPixelBuffer?
    CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &raw)
    let screenBuffer = try #require(raw)
    CIContext().render(
      CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 180)),
      to: screenBuffer
    )

    let start = FrameSynchronizer.now
    let writer = try VideoWriter(
      start: start,
      directory: assetsDir,
      screenSize: CGSize(width: 320, height: 180),
      projectID: created.id,
      targetAssetID: assetId,
      storage: storage,
      screenOnly: true
    )
    for i in 0..<24 {
      let time = start + CMTime(value: Int64(i), timescale: 30)
      try writer.append(screenBuffer, webcam: nil, at: time)
      try writer.append(silence(at: time), at: time)
      try await Task.sleep(for: .milliseconds(33))
    }
    let result = try await writer.finish()
    #expect(result.projectId == created.id)
    #expect(result.assetId == assetId)
    #expect(result.path == assetsDir.appendingPathComponent("\(assetId).mov").path)
    let recordedAsset = AVURLAsset(url: URL(fileURLWithPath: result.path))
    #expect(try await recordedAsset.loadTracks(withMediaType: .video).count == 1)
    #expect(try await recordedAsset.loadTracks(withMediaType: .audio).count == 1)
    #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("Media/sources.mov").path))
  }

  @Test @MainActor func editorRejectsFlattenedV2LayoutEdit() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    let mp4URL = base.appendingPathComponent("flat.mp4")
    try await writeSolidMP4(to: mp4URL, color: CIColor(red: 0, green: 0, blue: 1), durationSeconds: 0.6, includeAudio: true)

    let storage = ProjectStorageService(base: base, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    let flat = try await storage.add(mp4URL)
    #expect(flat.flattened)
    let (loaded, sourceURL) = try await storage.load(flat.id)
    let timeline = try await EditComposition.make(loaded, sourceURL)
    let registry = TestRegistry()
    let session = EditorSession(loaded, url: sourceURL, timeline: timeline, registry: registry, storage: storage)
    defer { session.close() }

    var changedEdit = loaded.edit
    changedEdit.layout.color = "FF0000"
    let payload = EditPayload(
      edit: changedEdit,
      assets: loaded.assets,
      clips: loaded.clips,
      tracks: loaded.tracks,
      groups: loaded.groups,
      assetFolders: loaded.assetFolders
    )
    do {
      try await session.apply(payload, number: 1)
      Issue.record("Expected flattened v2 project to reject layout change")
    } catch let error as MediaFailure {
      #expect(error.localizedDescription.contains("flattened"))
    }
    #expect(session.project.edit.layout.color == loaded.edit.layout.color)
  }

  @Test @MainActor func editorUpdatesLiveAudioMixOnVolumeAndMute() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    let mp4URL = base.appendingPathComponent("audio.mp4")
    try await writeSolidMP4(to: mp4URL, color: CIColor(red: 0, green: 1, blue: 0), durationSeconds: 0.6, includeAudio: true)

    let storage = ProjectStorageService(base: base, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    let added = try await storage.add(mp4URL)
    let (loaded, sourceURL) = try await storage.load(added.id)
    let timeline = try await EditComposition.make(loaded, sourceURL)
    let registry = TestRegistry()
    let session = EditorSession(loaded, url: sourceURL, timeline: timeline, registry: registry, storage: storage)
    defer { session.close() }

    func currentVolume() -> Float? {
      guard let params = session.player.currentItem?.audioMix?.inputParameters.first else { return nil }
      var startVol: Float = -1
      var endVol: Float = -1
      var range = CMTimeRange.zero
      guard params.getVolumeRamp(for: .zero, startVolume: &startVol, endVolume: &endVol, timeRange: &range) else {
        return nil
      }
      return startVol
    }

    let initial = try #require(currentVolume())
    #expect(abs(initial - 1.0) < 0.001)

    var quieter = loaded.edit
    quieter.volume = 0.25
    try await session.apply(quieter, number: 1)
    let lowered = try #require(currentVolume())
    #expect(abs(lowered - 0.25) < 0.001)

    var muted = quieter
    muted.muted = true
    try await session.apply(muted, number: 2)
    let silenced = try #require(currentVolume())
    #expect(abs(silenced - 0.0) < 0.001)
  }

  @Test @MainActor func flushPrecedesDiskReadOnAssetMutation() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let storage = ProjectStorageService(base: base, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    let (created, folder) = try await storage.createEmptyProject(name: "Flush Safety")
    let timeline = try await EditComposition.make(created, folder, projectFolder: folder)
    let registry = TestRegistry()
    let session = EditorSession(created, url: folder, timeline: timeline, registry: registry, storage: storage, projectFolder: folder)
    defer { session.close() }

    // Apply an edit without waiting for the 450ms debounce timer.
    var edited = created.edit
    edited.volume = 0.4
    try await session.apply(edited, number: 1)

    // Flush immediately before mutating project.json on disk (matching ProjectBridge).
    try await session.flush()
    try await session.flush() // Idempotent no-op when stored == revision.
    _ = try await storage.createAiPlaceholder(
      created.id,
      label: "B-Roll Slot",
      durationMs: 2000,
      width: 1920,
      height: 1080,
      prompt: "Code scrolling"
    )
    let (reloaded, _) = try await storage.load(created.id)
    try await session.syncProject(reloaded)

    #expect(abs(session.project.edit.volume - 0.4) < 0.001)
    #expect(session.project.assets.count == 1)
    #expect(session.project.assets.first?.label == "B-Roll Slot")
  }

  // MARK: - Tracks (schema v3)

  private func solidProject(_ storage: ProjectStorageService, base: URL) async throws -> MovieProject {
    let id = try await storage.createEmptyProject(name: "Tracks").0.id
    let colors = [("Red", CIColor(red: 1, green: 0, blue: 0)), ("Blue", CIColor(red: 0, green: 0, blue: 1))]
    for (name, color) in colors {
      let url = base.appendingPathComponent("\(name).mp4")
      try await writeSolidMP4(to: url, color: color, includeAudio: true)
      _ = try await storage.importAsset(id, from: url, label: name)
    }
    var project = try await storage.load(id).0
    project.tracks = project.assets.map { TimelineTrack(id: UUID().uuidString, kind: "video", name: $0.label) }
    project.clips = zip(project.assets, project.tracks).map { asset, track in
      TimelineClip(id: UUID().uuidString, assetId: asset.id, trackId: track.id, sourceRole: "video",
                   sourceStartMs: 0, sourceEndMs: 500, timelineStartMs: 0, timelineEndMs: 500,
                   muted: false, volume: 1, fitMode: "fill", placeholder: false)
    }
    return project
  }

  /// The colour in the middle of a real composed frame.
  private func composedColor(_ timeline: EditComposition, _ layout: CanvasLayout) async throws -> String {
    let generator = AVAssetImageGenerator(asset: timeline.asset)
    generator.videoComposition = timeline.video(layout, height: 360)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    let image = try await generator.image(at: CMTime(value: 200, timescale: 1000)).image
    var pixel = [UInt8](repeating: 0, count: 4)
    CIContext().render(CIImage(cgImage: image), toBitmap: &pixel, rowBytes: 4,
                       bounds: CGRect(x: image.width / 2, y: image.height / 2, width: 1, height: 1),
                       format: .RGBA8, colorSpace: VideoLayout.space)
    if pixel[0] > 180 && pixel[2] < 80 { return "red" }
    if pixel[2] > 180 && pixel[0] < 80 { return "blue" }
    return "canvas"
  }

  @Test func trackOrderHiddenSoloAndMuteReachTheComposedFrame() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let storage = ProjectStorageService(base: base, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    var project = try await solidProject(storage, base: base)
    let folder = try await storage.location(project.id)
    let layout = project.edit.layout
    let original = project.tracks

    let timeline = try await EditComposition.make(project, folder, projectFolder: folder)
    #expect(try await composedColor(timeline, layout) == "red")
    #expect(timeline.audioTracks.count == 2)

    // The same result comes from a full build and from the quick update.
    func colors(_ tracks: [TimelineTrack]) async throws -> [String] {
      project.tracks = tracks
      let rebuilt = try await EditComposition.make(project, folder, projectFolder: folder)
      let updated = timeline.withUpdatedPicture(tracks: tracks, clips: project.clips)
      #expect(updated.asset === timeline.asset)
      return [try await composedColor(rebuilt, layout), try await composedColor(updated, layout)]
    }
    #expect(try await colors(original.reversed()) == ["blue", "blue"])
    var tracks = original
    tracks[0].hidden = true
    #expect(try await colors(tracks) == ["blue", "blue"])
    #expect(try await EditComposition.make(project, folder, projectFolder: folder).audioTracks.count == 2)
    tracks[1].hidden = true
    #expect(try await colors(tracks) == ["canvas", "canvas"])
    tracks = original
    tracks[1].solo = true
    #expect(try await colors(tracks) == ["blue", "blue"])
    tracks = original
    tracks[0].frame = LayerStyle(x: 0, y: 0, width: 200, height: 200, radius: 0)
    #expect(try await colors(tracks) == ["blue", "blue"])

    // A muted track keeps its picture and loses its sound.
    tracks = original
    tracks[0].muted = true
    #expect(try await colors(tracks) == ["red", "red"])
    #expect(try await EditComposition.make(project, folder, projectFolder: folder).audioTracks.count == 1)

    // Empty user tracks add nothing to the AVFoundation composition.
    for n in 0..<20 {
      tracks.insert(TimelineTrack(id: UUID().uuidString, kind: "video", name: "Empty \(n)"), at: 0)
    }
    project.tracks = tracks
    #expect(try await EditComposition.make(project, folder, projectFolder: folder).sources.count == 2)
  }

  @Test func trackDetailsAreReusedUntilTheFileChanges() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    let url = base.appendingPathComponent("clip.mp4")
    try await writeSolidMP4(to: url, color: CIColor(red: 1, green: 0, blue: 0), durationSeconds: 0.6, includeAudio: true)
    let cache = EditAssetCache()
    let first = try await cache.info(for: url)
    let again = try await cache.info(for: url)
    let track = try #require(first.videoTracks.first)
    #expect(again.asset === first.asset)
    #expect(again.videoTracks.first === track)
    #expect(first.audioTracks.count == 1)
    #expect(abs(try #require(first.videoTimeRanges[track.trackID]).duration.seconds - 0.6) < 0.01)

    try FileManager.default.removeItem(at: url)
    try await writeSolidMP4(to: url, color: CIColor(red: 0, green: 0, blue: 1), durationSeconds: 0.3)
    let changed = try await cache.info(for: url)
    let newTrack = try #require(changed.videoTracks.first)
    #expect(changed.asset !== first.asset)
    #expect(changed.audioTracks.isEmpty)
    #expect(abs(try #require(changed.videoTimeRanges[newTrack.trackID]).duration.seconds - 0.3) < 0.01)
  }

  /// 300 clips on two tracks that overlap, with a gap after every pair.
  private func largeProject(_ storage: ProjectStorageService, base: URL) async throws -> MovieProject {
    var project = try await solidProject(storage, base: base)
    let pair = project.clips
    project.clips = (0..<300).map { n in
      var clip = pair[n % 2]
      clip.id = UUID().uuidString
      clip.timelineStartMs = Int64(n / 2) * 1000 + Int64(n % 2) * 200
      clip.timelineEndMs = clip.timelineStartMs + 500
      clip.volume = n % 4 < 2 ? 1 : 0.5
      return clip
    }
    return project
  }

  /// Measures the mixed samples: `getVolumeRamp` reports steady levels even when the sound fades.
  @Test func soundKeepsItsLevelUntilTheEndOfEveryClip() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let storage = ProjectStorageService(base: base, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    var project = try await solidProject(storage, base: base)
    let url = base.appendingPathComponent("Tone.mp4")
    try await writeSolidMP4(to: url, color: .white, durationSeconds: 4, includeAudio: true, tone: true)
    let tone = try await storage.importAsset(project.id, from: url, label: "Tone")
    let clips = project.clips
    project = try await storage.load(project.id).0
    project.tracks = clips.map { TimelineTrack(id: $0.trackId, kind: "video", name: "Track") }
    func clip(_ start: Int64, _ end: Int64, _ volume: Double) -> TimelineClip {
      var clip = clips[0]
      clip.id = UUID().uuidString
      clip.assetId = tone.id
      (clip.sourceStartMs, clip.sourceEndMs) = (start, end)
      (clip.timelineStartMs, clip.timelineEndMs) = (start, end)
      clip.volume = volume
      return clip
    }
    // The picture of the last clip outlasts the sound, as in every real recording.
    var picture = clips[1]
    (picture.timelineStartMs, picture.timelineEndMs) = (3600, 4100)
    picture.muted = true
    project.clips = [clip(0, 1000, 1), clip(1000, 2000, 0.5), clip(2500, 3900, 1), picture]

    let folder = try await storage.location(project.id)
    let timeline = try await EditComposition.make(project, folder, projectFolder: folder)
    let reader = try AVAssetReader(asset: timeline.asset)
    let output = AVAssetReaderAudioMixOutput(
      audioTracks: try await timeline.asset.loadTracks(withMediaType: .audio),
      audioSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
        AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
      ])
    output.audioMix = timeline.mix(project.edit)
    reader.add(output)
    #expect(reader.startReading())
    var samples: [Int16] = []
    while let sample = output.copyNextSampleBuffer() {
      guard let data = try sample.dataBuffer?.dataBytes() else { continue }
      data.withUnsafeBytes { samples.append(contentsOf: $0.bindMemory(to: Int16.self)) }
    }
    func level(_ seconds: Double) throws -> Double {
      let start = Int(seconds * 48000)
      try #require(samples.count >= start + 2400)
      return sqrt(samples[start..<(start + 2400)].reduce(0) { $0 + Double($1) * Double($1) } / 2400)
    }
    let full = try level(0.3)
    #expect(full > 1000)
    for (time, volume) in [(0.6, 1.0), (0.9, 1), (1.2, 0.5), (1.9, 0.5), (2.2, 0), (2.6, 1), (3.2, 1), (3.8, 1)] {
      #expect(abs(try level(time) / full - volume) < 0.03, "at \(time) s")
    }
  }

  @Test func largeTimelineHasTheExpectedSegmentsAndSound() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let storage = ProjectStorageService(base: base, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    let project = try await largeProject(storage, base: base)
    let folder = try await storage.location(project.id)
    let timeline = try await EditComposition.make(project, folder, projectFolder: folder)

    // Each pair makes: upper alone, both, lower alone, then a gap (none at the end).
    var expected: [(Int64, Int64, [String])] = []
    for n in stride(from: 0, to: 300, by: 2) {
      let start = Int64(n / 2) * 1000
      let (upper, lower) = (project.clips[n].id, project.clips[n + 1].id)
      expected.append((start, start + 200, [upper]))
      expected.append((start + 200, start + 500, [lower, upper]))
      expected.append((start + 500, start + 700, [lower]))
      if n < 298 { expected.append((start + 700, start + 1000, [])) }
    }
    #expect(timeline.multiSegments.count == expected.count)
    for (segment, want) in zip(timeline.multiSegments, expected) {
      #expect(segment.range.start == CMTime(value: want.0, timescale: 1000))
      #expect(segment.range.end == CMTime(value: want.1, timescale: 1000))
      #expect(segment.layers.map(\.clipId) == want.2)
    }

    var edit = project.edit
    edit.volume = 0.5
    for mix in [timeline.mix(edit), timeline.preparingMix(for: edit).mix(edit)] {
      let parameters = try #require(mix).inputParameters
      #expect(parameters.count == timeline.audioTracks.count)
      for (params, spec) in zip(parameters, timeline.audioTracks) {
        #expect(spec.slices.count == 150)
        for slice in spec.slices {
          var (from, to, range) = (Float(-1), Float(-1), CMTimeRange.zero)
          let middle = slice.range.start + CMTimeMultiplyByRatio(slice.range.duration, multiplier: 1, divisor: 2)
          #expect(params.getVolumeRamp(for: middle, startVolume: &from, endVolume: &to, timeRange: &range))
          #expect(from == slice.volume * 0.5 && to == from)
        }
      }
    }
    // Another volume must not get the prepared mix.
    var muted = edit
    muted.muted = true
    let prepared = timeline.preparingMix(for: edit)
    #expect(prepared.mix(edit) === prepared.mix(edit))
    #expect(prepared.mix(muted) !== prepared.mix(edit))
  }

  @Test func libraryFromTheOldAppNameIsKept() async throws {
    let fm = FileManager.default
    let support = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: support) }
    let old = support.appendingPathComponent("FrameCast")
    let new = support.appendingPathComponent("RECedit")
    #expect(AppFolder.adopt(in: support).path == new.path)
    #expect(!fm.fileExists(atPath: new.path))

    func storage(_ base: URL) -> ProjectStorageService {
      ProjectStorageService(base: base, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    }
    let kept = try await storage(old).create(layout: .init()).0.id
    let (binned, folder) = try await storage(old).create(layout: .init())
    let trash = old.appendingPathComponent("Projects/.FrameCastTrash")
    try fm.createDirectory(at: trash, withIntermediateDirectories: true)
    try fm.moveItem(at: folder, to: trash.appendingPathComponent(binned.id))

    #expect(AppFolder.adopt(in: support).path == new.path)
    #expect(!fm.fileExists(atPath: old.path))
    let library = storage(new)
    #expect(try await library.list().count == 2)
    _ = try await library.manage(binned.id, action: .restore, name: "")
    #expect(fm.fileExists(atPath: new.appendingPathComponent("Projects/\(binned.id)/project.json").path))
    _ = try await library.manage(kept, action: .trash, name: "")
    #expect(fm.fileExists(atPath: new.appendingPathComponent("Projects/.RECeditTrash/\(kept)").path))

    // An older build ran again: its new project joins, and one found in both places stays in both.
    let later = try await storage(old).create(layout: .init()).0.id
    let copy = old.appendingPathComponent("Projects/\(binned.id)")
    try fm.createDirectory(at: copy, withIntermediateDirectories: true)
    try Data("old".utf8).write(to: copy.appendingPathComponent("project.json"))
    #expect(AppFolder.adopt(in: support).path == new.path)
    #expect(fm.fileExists(atPath: new.appendingPathComponent("Projects/\(later)/project.json").path))
    #expect(try Data(contentsOf: copy.appendingPathComponent("project.json")) == Data("old".utf8))
    #expect(try await storage(new).list().count == 3)
  }

  @Test @MainActor func newestOverlappingEditWins() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let storage = ProjectStorageService(base: base, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    let project = try await largeProject(storage, base: base)
    try await storage.saveProject(project, id: project.id)
    let folder = try await storage.location(project.id)
    let session = EditorSession(project, url: folder,
      timeline: try await EditComposition.make(project, folder, projectFolder: folder),
      registry: TestRegistry(), storage: storage, projectFolder: folder)
    defer { session.close() }
    func trim(_ end: Int64, _ number: Int64) async throws {
      var clips = project.clips
      clips[299].sourceEndMs = end
      clips[299].timelineEndMs = clips[299].timelineStartMs + end
      try await session.apply(EditPayload(edit: project.edit, assets: project.assets, clips: clips,
        tracks: project.tracks, groups: [], assetFolders: nil), number: number)
    }
    async let first: Void = trim(450, 1)
    async let second: Void = trim(400, 2)
    async let third: Void = trim(350, 3)
    _ = try await (first, second, third)
    #expect(session.revision == 3)
    #expect(session.project.clips[299].sourceEndMs == 350)
    #expect(session.timeline.duration == CMTime(value: 149_200 + 350, timescale: 1000))
    // An edit that cannot be built still reports its error and changes nothing.
    await #expect(throws: (any Error).self) { try await trim(-10, 4) }
    #expect(session.revision == 3)
  }

  @Test @MainActor func editorAppliesTrackChangesWithoutReloading() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let storage = ProjectStorageService(base: base, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    let project = try await solidProject(storage, base: base)
    try await storage.saveProject(project, id: project.id)
    let folder = try await storage.location(project.id)
    let session = EditorSession(project, url: folder,
      timeline: try await EditComposition.make(project, folder, projectFolder: folder),
      registry: TestRegistry(), storage: storage, projectFolder: folder)
    defer { session.close() }
    func apply(_ tracks: [TimelineTrack], _ number: Int64) async throws {
      try await session.apply(EditPayload(edit: project.edit, assets: project.assets, clips: project.clips,
        tracks: tracks, groups: [], assetFolders: nil), number: number)
    }
    let item = session.player.currentItem
    let picture = item?.videoComposition
    try await apply(project.tracks.reversed(), 1)
    #expect(session.player.currentItem === item)
    #expect(item?.videoComposition !== picture)
    #expect(try await composedColor(session.timeline, project.edit.layout) == "blue")

    var muted = project.tracks
    muted[0].muted = true
    try await apply(muted, 2)
    #expect(session.timeline.audioTracks.count == 1)
    try await session.flush()
    #expect(try ProjectStorageService.read(folder).tracks == muted)
  }

  /// Red screen and blue camera, with `role` hidden by the layout.
  private func recordedProject(hiding role: String, _ storage: ProjectStorageService) async throws -> MovieProject {
    func buffer(_ color: CIColor) throws -> CVPixelBuffer {
      var raw: CVPixelBuffer?
      CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &raw)
      let result = try #require(raw)
      CIContext().render(CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 180)), to: result)
      return result
    }
    var layout = CanvasLayout()
    if role == "camera" { layout.camera.visible = false } else { layout.screen.visible = false }
    let (created, folder) = try await storage.create(layout: layout)
    let screen = try buffer(CIColor(red: 1, green: 0, blue: 0))
    let camera = try buffer(CIColor(red: 0, green: 0, blue: 1))
    let start = FrameSynchronizer.now
    let size = CGSize(width: 320, height: 180)
    let writer = try VideoWriter(start: start, directory: folder.appendingPathComponent("Media"),
                                 screenSize: size, cameraSize: size, projectID: created.id, storage: storage)
    for index in 0..<20 {
      let time = start + CMTime(value: Int64(index), timescale: 30)
      try writer.append(screen, webcam: camera, at: time)
      try writer.append(silence(at: time), at: time)
      try await Task.sleep(for: .milliseconds(33))
    }
    _ = try await writer.finish()
    return try await storage.load(created.id).0
  }

  /// The project file an older app version would have written.
  private func olderFile(_ project: MovieProject, version: Int) throws -> [String: Any] {
    var file = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as? [String: Any])
    file["version"] = version
    file["tracks"] = nil
    if version == 1 {
      for key in ["assets", "clips", "groups", "sourcesAdopted"] { file[key] = nil }
      return file
    }
    let clips = try #require(file["clips"] as? [[String: Any]])
    file["clips"] = clips.map { clip in
      var clip = clip
      clip["track"] = clip["sourceRole"]
      clip["zIndex"] = clip["sourceRole"] as? String == "camera" ? 1 : 0
      clip["trackId"] = nil
      clip["sourceRole"] = nil
      return clip
    }
    return file
  }

  private func composedPixels(_ timeline: EditComposition, _ layout: CanvasLayout) async throws -> [UInt8] {
    let generator = AVAssetImageGenerator(asset: timeline.asset)
    generator.videoComposition = timeline.video(layout, height: 360)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    let image = try await generator.image(at: CMTime(value: 200, timescale: 1000)).image
    #expect(image.width == 640 && image.height == 360)
    var pixels = [UInt8](repeating: 0, count: 640 * 360 * 4)
    CIContext().render(CIImage(cgImage: image), toBitmap: &pixels, rowBytes: 640 * 4,
                       bounds: CGRect(x: 0, y: 0, width: 640, height: 360),
                       format: .RGBA8, colorSpace: VideoLayout.space)
    return pixels
  }

  @Test(arguments: [("camera", 1), ("camera", 2), ("screen", 1), ("screen", 2)])
  @MainActor func layerHiddenByLayoutStaysHiddenAfterAnEdit(role: String, version: Int) async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let storage = ProjectStorageService(base: base, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    let recorded = try await recordedProject(hiding: role, storage)
    let folder = try await storage.location(recorded.id)
    let file = try olderFile(recorded, version: version)
    try JSONSerialization.data(withJSONObject: file).write(to: folder.appendingPathComponent("project.json"))

    let (project, url) = try await storage.load(recorded.id)
    let layout = project.edit.layout
    let hiddenClip = try #require(project.clips.first { $0.sourceRole == role })
    let hiddenTracks = project.tracks.filter { $0.hidden }
    #expect(hiddenTracks.map { $0.id } == [hiddenClip.trackId])
    let opened = try await EditComposition.make(project, url)
    #expect(!opened.isMultiAsset)
    let before = try await composedPixels(opened, layout)

    let session = EditorSession(project, url: url, timeline: opened, registry: TestRegistry(), storage: storage)
    defer { session.close() }
    func apply(_ tracks: [TimelineTrack], _ number: Int64) async throws -> [UInt8] {
      try await session.apply(EditPayload(edit: project.edit, assets: project.assets, clips: project.clips,
        tracks: tracks, groups: project.groups, assetFolders: nil), number: number)
      return try await composedPixels(session.timeline, layout)
    }
    /// The largest difference between two frames, allowing for rounding.
    func difference(_ a: [UInt8], _ b: [UInt8]) -> Int {
      zip(a, b).map { abs(Int($0) - Int($1)) }.max() ?? 0
    }
    var tracks = project.tracks
    tracks[0].name = "Renamed"
    let renamed = try await apply(tracks, 1)
    #expect(difference(before, renamed) <= 2)
    tracks.swapAt(0, 1)
    let reordered = try await apply(tracks, 2)
    #expect(difference(before, reordered) <= 2)
    #expect(session.timeline.isMultiAsset)

    tracks = project.tracks
    for i in tracks.indices { tracks[i].hidden = false }
    let shown = try await apply(tracks, 3)
    // Middle of the camera and of the screen in the default layout, from the top left.
    let spot = role == "camera" ? (x: 592, y: 313) : (x: 270, y: 180)
    let offset = (spot.y * 640 + spot.x) * 4
    let channel = role == "camera" ? 2 : 0
    #expect(before[offset + channel] < 60)
    #expect(shown[offset + channel] > 180)
  }

  @Test func clipRenderedV2ProjectKeepsLayersVisible() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let storage = ProjectStorageService(base: base, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    let recorded = try await recordedProject(hiding: "camera", storage)
    var file = try olderFile(recorded, version: 2)
    // A clip with its own frame always used the clip renderer.
    var clips = try #require(file["clips"] as? [[String: Any]])
    clips[0]["layerOverride"] = try JSONSerialization.jsonObject(
      with: JSONEncoder().encode(LayerStyle(x: 0, y: 0, width: 800, height: 600)))
    file["clips"] = clips
    let project = try MovieProject.decode(JSONSerialization.data(withJSONObject: file))
    #expect(project.tracks.allSatisfy { !$0.hidden })
  }

  /// A recording plays through `edit.ranges` until its tracks or clips change.
  @Test func changedRecordingRendersItsClipsAndSelection() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    let movie = base.appendingPathComponent("flat.mp4")
    try await writeSolidMP4(to: movie, color: CIColor(red: 0, green: 0, blue: 1), includeAudio: true)
    let storage = ProjectStorageService(base: base, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    let id = try await storage.add(movie).id
    var (project, url) = try await storage.load(id)
    #expect(project.version == 3 && project.tracks.map(\.name) == ["Main"])
    #expect(!EditComposition.usesMultiAssetTimeline(project))

    // Names and colours are not part of the picture.
    project.tracks[0].name = "Renamed"
    project.tracks[0].color = "FF0000"
    #expect(!EditComposition.usesMultiAssetTimeline(project))

    // A cut stored only in `edit.ranges` still cuts, although the clips show the whole take.
    var cut = project
    cut.edit.ranges = [[0, 100], [200, 300]]
    #expect(!EditComposition.usesMultiAssetTimeline(cut))
    #expect(abs(try await EditComposition.make(cut, url).duration.seconds - 0.2) < 0.001)
    try cut.select([[50, 150]])
    #expect(cut.edit.ranges == [[50, 100], [200, 250]])
    #expect(cut.clips.map(\.timelineEndMs) == [50, 100])

    project.tracks[0].hidden = true
    let hidden = try await EditComposition.make(project, url)
    #expect(hidden.isMultiAsset && hidden.activeMultiLayers(at: .zero).isEmpty)
    try project.select([[100, 300]])
    #expect(project.clips.map(\.timelineEndMs) == [200])
    #expect(project.clips.map(\.sourceStartMs) == [100])
    #expect(try await EditComposition.make(project, url).duration == CMTime(value: 200, timescale: 1000))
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

final class SchemaV2Tests: XCTestCase {
  private let projID = "10000000-0000-4000-8000-000000000001"
  private let assetID1 = "20000000-0000-4000-8000-000000000001"
  private let assetID2 = "20000000-0000-4000-8000-000000000002"
  private let clipID1 = "30000000-0000-4000-8000-000000000001"
  private let clipID2 = "30000000-0000-4000-8000-000000000002"
  private let clipID3 = "30000000-0000-4000-8000-000000000003"
  private let groupID1 = "40000000-0000-4000-8000-000000000001"
  /// Shared by the tests below: front to back, then sound.
  private let overlayTrackID = "60000000-0000-4000-8000-000000000001"
  private let cameraTrackID = "60000000-0000-4000-8000-000000000002"
  private let screenTrackID = "60000000-0000-4000-8000-000000000003"
  private var testTracks: [TimelineTrack] {
    [
      TimelineTrack(id: overlayTrackID, kind: "video", name: "Overlay"),
      TimelineTrack(id: cameraTrackID, kind: "video", name: "Camera"),
      TimelineTrack(id: screenTrackID, kind: "video", name: "Screen"),
    ]
  }
  private let visualID1 = "50000000-0000-4000-8000-000000000001"

  private func makeAsset(
    id: String? = nil,
    kind: String = "imported_video",
    label: String = "Sample Asset",
    relativeMediaPath: String? = nil,
    mediaDurationMs: Int64 = 5000,
    fps: Double = 30.0,
    origin: String = "imported",
    metadata: AssetMetadata? = nil
  ) -> ProjectAsset {
    let resolvedID = id ?? assetID1
    let resolvedPath: String? = kind == "ai_placeholder"
      ? relativeMediaPath
      : (relativeMediaPath ?? "Media/Assets/\(resolvedID).mp4")
    return ProjectAsset(
      id: resolvedID,
      kind: kind,
      label: label,
      relativeMediaPath: resolvedPath,
      mediaDurationMs: mediaDurationMs,
      width: 1920,
      height: 1080,
      fps: fps,
      audioRate: 48000,
      channels: 1,
      tracks: [:],
      createdAt: 1_700_000_000,
      origin: origin,
      metadata: metadata
    )
  }

  private func makeClip(
    id: String? = nil,
    assetId: String? = nil,
    trackId: String? = nil,
    sourceRole: String = "screen",
    sourceStartMs: Int64 = 0,
    sourceEndMs: Int64 = 3000,
    timelineStartMs: Int64 = 0,
    timelineEndMs: Int64 = 3000,
    groupId: String? = nil,
    volume: Double = 1.0,
    layerOverride: LayerStyle? = nil,
    placeholder: Bool = false
  ) -> TimelineClip {
    TimelineClip(
      id: id ?? clipID1,
      assetId: assetId ?? assetID1,
      trackId: trackId ?? screenTrackID,
      sourceRole: sourceRole,
      sourceStartMs: sourceStartMs,
      sourceEndMs: sourceEndMs,
      timelineStartMs: timelineStartMs,
      timelineEndMs: timelineEndMs,
      label: nil,
      groupId: groupId,
      muted: false,
      volume: volume,
      fitMode: "fit",
      layerOverride: layerOverride,
      placeholder: placeholder
    )
  }

  func testV0AndV1MigrationToV2() throws {
    let layout = CanvasLayout()
    let visual = VisualClip(
      id: visualID1,
      label: "Diagram",
      relativeMediaPath: "Media/Visuals/\(visualID1).mp4",
      mediaDurationMs: 4000,
      sourceStartMs: 0,
      sourceEndMs: 4000,
      timelineStartMs: 1000,
      timelineEndMs: 5000,
      muted: true,
      volume: 0.0,
      fitMode: "fill",
      origin: "ai_generated",
      prompt: "Draw flow",
      transcriptRef: "seg-2"
    )
    let v1 = MovieProject(
      version: 1,
      id: projID,
      name: "Tutorial",
      created: 1_700_000_000,
      modified: 1_700_000_100,
      duration: 10_000,
      editedDuration: 10_000,
      media: "Media/sources.mov",
      flattened: false,
      status: "ready",
      width: 1920,
      height: 1080,
      fps: 30,
      audioRate: 48000,
      channels: 1,
      trackOffsets: ["screen": 0, "camera": 0.02, "audio": 0],
      trackIDs: ["screen": 1, "camera": 2, "audio": 3],
      initialLayout: layout,
      edit: EditState(layout: layout, ranges: [[0, 3000], [4000, 8000]], volume: 0.75, muted: false, visualClips: [visual])
    )
    let migrated = try MovieProject.decode(JSONEncoder().encode(v1))
    XCTAssertEqual(migrated.version, 3)
    XCTAssertEqual(migrated.assets.count, 2)
    XCTAssertEqual(migrated.assets[0].kind, "screen_camera")
    XCTAssertEqual(migrated.assets[1].kind, "ai_video")
    XCTAssertEqual(migrated.assets[1].metadata?.prompt, "Draw flow")
    XCTAssertEqual(migrated.groups.count, 2)
    XCTAssertEqual(migrated.editedDuration, 7000)
    // Visual [1000, 5000] splits across [0, 3000] -> [1000, 3000] and [4000, 8000] -> [4000, 5000].
    let overlays = migrated.clips.filter { $0.trackId == migrated.tracks[0].id }
    XCTAssertEqual(migrated.tracks.map(\.name), ["Overlay", "Camera", "Screen", "Audio"])
    XCTAssertEqual(overlays.count, 2)
    XCTAssertEqual(overlays[0].timelineStartMs, 1000)
    XCTAssertEqual(overlays[0].timelineEndMs, 3000)
    XCTAssertEqual(overlays[0].sourceStartMs, 0)
    XCTAssertEqual(overlays[0].sourceEndMs, 2000)
    XCTAssertEqual(overlays[1].timelineStartMs, 3000)
    XCTAssertEqual(overlays[1].timelineEndMs, 4000)
    XCTAssertEqual(overlays[1].sourceStartMs, 3000)
    XCTAssertEqual(overlays[1].sourceEndMs, 4000)

    // v0 also migrates cleanly to v2.
    var v0Obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(v1)) as? [String: Any])
    v0Obj["version"] = 0
    v0Obj.removeValue(forKey: "thumbnail")
    let v0Migrated = try MovieProject.decode(JSONSerialization.data(withJSONObject: v0Obj))
    XCTAssertEqual(v0Migrated.version, 3)
    XCTAssertEqual(v0Migrated.thumbnail, "thumbnail.jpg")
    XCTAssertEqual(v0Migrated.editedDuration, 7000)

    // Flattened legacy v1 -> main clip without group.
    var flat = v1
    flat.flattened = true
    flat.edit.visualClips = nil
    flat.edit.ranges = [[0, 5000]]
    let flatMigrated = try MovieProject.decode(JSONEncoder().encode(flat))
    XCTAssertEqual(flatMigrated.assets.first?.kind, "flattened_legacy")
    XCTAssertEqual(flatMigrated.clips.count, 1)
    XCTAssertEqual(flatMigrated.tracks.map(\.name), ["Main"])
    XCTAssertEqual(flatMigrated.clips[0].sourceRole, "video")
    XCTAssertNil(flatMigrated.clips[0].groupId)
    XCTAssertTrue(flatMigrated.groups.isEmpty)
  }

  func testValidateV2ParityRules() throws {
    var project = MovieProject(id: projID, name: "V3", media: "", status: "ready")
    let placeholder = makeAsset(id: assetID2, kind: "ai_placeholder", origin: "placeholder")
    let real = makeAsset(id: assetID1)
    project.assets = [real, placeholder]
    project.tracks = testTracks
    project.clips = [
      makeClip(id: clipID1, assetId: assetID1, timelineStartMs: 0, timelineEndMs: 3000),
      makeClip(id: clipID2, assetId: assetID1, sourceStartMs: 0, sourceEndMs: 2000, timelineStartMs: 3000, timelineEndMs: 5000),
      makeClip(id: clipID3, assetId: assetID2, trackId: overlayTrackID, sourceRole: "video", sourceStartMs: 0, sourceEndMs: 2000, timelineStartMs: 1000, timelineEndMs: 3000, placeholder: true),
    ]
    XCTAssertNoThrow(try project.validateV2())

    // Same-track overlap rejected.
    var bad = project
    bad.clips[1].timelineStartMs = 2500
    XCTAssertThrowsError(try bad.validateV2())

    // Duplicate asset ID rejected (case-insensitive).
    bad = project
    bad.assets.append(makeAsset(id: assetID1.uppercased()))
    XCTAssertThrowsError(try bad.validateV2())

    // Dangling assetId rejected.
    bad = project
    bad.clips[0].assetId = UUID().uuidString
    XCTAssertThrowsError(try bad.validateV2())

    // Placeholder with path rejected; non-placeholder without path rejected.
    bad = project
    bad.assets[1].relativeMediaPath = "Media/Assets/x.mp4"
    XCTAssertThrowsError(try bad.validateV2())
    bad = project
    bad.assets[0].relativeMediaPath = nil
    XCTAssertThrowsError(try bad.validateV2())

    // Path traversal rejected.
    for path in ["Media/../secret.mp4", "Media\\a.mp4", "/abs/a.mp4", "Media/a.avi"] {
      bad = project
      bad.assets[0].relativeMediaPath = path
      XCTAssertThrowsError(try bad.validateV2(), "Expected rejection for \(path)")
    }

    // Group consistency enforced.
    bad = project
    bad.groups = [ClipGroup(id: groupID1, name: "G", clipIds: [clipID1], createdAt: 1)]
    XCTAssertThrowsError(try bad.validateV2())
    bad.clips[0].groupId = groupID1
    XCTAssertNoThrow(try bad.validateV2())

    // Invalid layerOverride rejected.
    bad = project
    bad.clips[0].layerOverride = LayerStyle(x: 0, y: 0, width: 0, height: 100)
    XCTAssertThrowsError(try bad.validateV2())

    // UTF-8 byte caps enforced.
    bad = project
    bad.assets[0].label = String(repeating: "😀", count: 126)
    XCTAssertThrowsError(try bad.validateV2())
    bad = project
    bad.assets[0].metadata = AssetMetadata(prompt: String(repeating: "p", count: SchemaV2.maxPromptBytes + 1))
    XCTAssertThrowsError(try bad.validateV2())

    // NaN/Inf rejected.
    bad = project
    bad.assets[0].fps = .nan
    XCTAssertThrowsError(try bad.validateV2())
    bad = project
    bad.clips[0].volume = .infinity
    XCTAssertThrowsError(try bad.validateV2())

    // >200 assets rejected.
    bad = project
    bad.clips = []
    var manyAssets: [ProjectAsset] = []
    for i in 0...SchemaV2.maxAssets {
      let id = String(format: "20000000-0000-4000-8000-%012d", i)
      manyAssets.append(makeAsset(id: id))
    }
    bad.assets = manyAssets
    XCTAssertThrowsError(try bad.validateV2())

    // >500 clips rejected.
    bad = project
    bad.assets = [makeAsset(id: assetID1, mediaDurationMs: 100_000)]
    var manyClips: [TimelineClip] = []
    for i in 0...SchemaV2.maxClips {
      let id = String(format: "30000000-0000-4000-8000-%012d", i)
      let start = Int64(i) * 100
      manyClips.append(makeClip(
        id: id,
        assetId: assetID1,
        sourceStartMs: 0,
        sourceEndMs: 100,
        timelineStartMs: start,
        timelineEndMs: start + 100
      ))
    }
    bad.clips = manyClips
    XCTAssertThrowsError(try bad.validateV2())
  }

  func testMigrationBackupCreatedOnceAndPreviousKept() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let folder = base.appendingPathComponent(projID)
    try FileManager.default.createDirectory(at: folder.appendingPathComponent("Backups"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: folder.appendingPathComponent("Media"), withIntermediateDirectories: true)

    let v1 = MovieProject(
      version: 1,
      id: projID,
      name: "Original V1",
      duration: 5000,
      editedDuration: 5000,
      media: "Media/sources.mov",
      status: "ready",
      edit: EditState(ranges: [[0, 5000]])
    )
    let rawV1 = try JSONEncoder().encode(v1)
    try rawV1.write(to: folder.appendingPathComponent("project.json"), options: .atomic)

    var v2 = try MovieProject.decode(rawV1)
    v2.name = "First V2 Save"
    try ProjectStorageService.write(v2, to: folder)

    let v1BackupURL = folder.appendingPathComponent("Backups/v1-before-v2.json")
    let prevBackupURL = folder.appendingPathComponent("Backups/previous.json")
    XCTAssertEqual(try Data(contentsOf: v1BackupURL), rawV1)
    XCTAssertEqual(try Data(contentsOf: prevBackupURL), rawV1)

    // Files saved before `sourcesAdopted` existed are recognised by their assets and clips.
    var older = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(v2)) as? [String: Any])
    older["sourcesAdopted"] = nil
    XCTAssertTrue(try MovieProject.decode(JSONSerialization.data(withJSONObject: older)).sourcesAdopted)

    // Subsequent v2 write updates previous.json but preserves v1-before-v2.json intact.
    v2.name = "Second V2 Save"
    try ProjectStorageService.write(v2, to: folder)
    XCTAssertEqual(try Data(contentsOf: v1BackupURL), rawV1)
    let prevDecoded = try MovieProject.decode(Data(contentsOf: prevBackupURL))
    XCTAssertEqual(prevDecoded.name, "First V2 Save")
  }

  func testEmptyProjectPlaceholderAndDeleteAssetSafety() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let storage = ProjectStorageService(base: base, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    let (created, folder) = try await storage.createEmptyProject(name: "Multi-Clip")
    XCTAssertEqual(created.version, 3)
    XCTAssertTrue(created.isEmptyV2Project)

    let (loaded, loadedURL) = try await storage.load(created.id)
    XCTAssertEqual(loaded.id, created.id)
    XCTAssertEqual(loadedURL, folder)

    let placeholder = try await storage.createAiPlaceholder(
      created.id,
      label: "Intro B-Roll",
      durationMs: 4000,
      width: 1920,
      height: 1080,
      prompt: "Modern studio intro"
    )
    XCTAssertEqual(placeholder.kind, "ai_placeholder")
    XCTAssertNil(placeholder.relativeMediaPath)

    // Referenced asset cannot be deleted.
    var withClip = try ProjectStorageService.read(folder)
    withClip.tracks = testTracks
    withClip.clips.append(makeClip(id: clipID1, assetId: placeholder.id, trackId: overlayTrackID, sourceRole: "video", placeholder: true))
    try await storage.saveProject(withClip, id: created.id)
    do {
      try await storage.deleteAsset(created.id, assetId: placeholder.id)
      XCTFail("Expected referenced asset deletion to fail")
    } catch is MediaFailure {}

    // Create dummy managed file under Media/Assets/, plus protected files under Media/sources.mov and Media/Visuals/.
    let fm = FileManager.default
    let assetsDir = folder.appendingPathComponent("Media/Assets")
    let visualsDir = folder.appendingPathComponent("Media/Visuals")
    try fm.createDirectory(at: assetsDir, withIntermediateDirectories: true)
    try fm.createDirectory(at: visualsDir, withIntermediateDirectories: true)
    let managedAssetID = UUID().uuidString
    let protectedSourceID = UUID().uuidString
    let protectedVisualID = UUID().uuidString
    let managedURL = assetsDir.appendingPathComponent("\(managedAssetID).mp4")
    let sourcesURL = folder.appendingPathComponent("Media/sources.mov")
    let visualURL = visualsDir.appendingPathComponent("\(protectedVisualID).mp4")
    try Data("managed".utf8).write(to: managedURL)
    try Data("source".utf8).write(to: sourcesURL)
    try Data("visual".utf8).write(to: visualURL)

    var p = try ProjectStorageService.read(folder)
    p.assets.append(makeAsset(id: managedAssetID, relativeMediaPath: "Media/Assets/\(managedAssetID).mp4"))
    p.assets.append(makeAsset(id: protectedSourceID, kind: "screen_camera", relativeMediaPath: "Media/sources.mov", origin: "recorded"))
    p.assets.append(makeAsset(id: protectedVisualID, relativeMediaPath: "Media/Visuals/\(protectedVisualID).mp4"))
    try await storage.saveProject(p, id: created.id)

    try await storage.deleteAsset(created.id, assetId: managedAssetID)
    XCTAssertFalse(fm.fileExists(atPath: managedURL.path))

    try await storage.deleteAsset(created.id, assetId: protectedSourceID)
    XCTAssertTrue(fm.fileExists(atPath: sourcesURL.path))

    try await storage.deleteAsset(created.id, assetId: protectedVisualID)
    XCTAssertTrue(fm.fileExists(atPath: visualURL.path))
  }

  func testEditPayloadDecoding() throws {
    let asset = makeAsset(id: assetID1)
    let clip = makeClip(id: clipID1, assetId: assetID1)
    let payload: [String: Any] = [
      "layout": try JSONSerialization.jsonObject(with: JSONEncoder().encode(CanvasLayout())),
      "ranges": [[0, 3000]],
      "volume": 0.9,
      "muted": false,
      "assets": [try JSONSerialization.jsonObject(with: JSONEncoder().encode(asset))],
      "clips": [try JSONSerialization.jsonObject(with: JSONEncoder().encode(clip))],
      "tracks": [["id": screenTrackID, "kind": "video", "name": "Screen"]],
      "groups": [],
    ]
    let json = String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)
    let decoded = try EditPayload.decode(json)
    XCTAssertEqual(decoded.edit.volume, 0.9)
    XCTAssertEqual(decoded.assets?.count, 1)
    XCTAssertEqual(decoded.clips?.count, 1)
    XCTAssertEqual(decoded.groups?.count, 0)
    // Missing track fields take their defaults.
    XCTAssertEqual(decoded.tracks, [TimelineTrack(id: screenTrackID, kind: "video", name: "Screen")])

    // Plain v1 editJson without v2 keys leaves optional arrays nil.
    let v1Json = try EditState(ranges: [[0, 1000]]).jsonString()
    let v1Decoded = try EditPayload.decode(v1Json)
    XCTAssertNil(v1Decoded.assets)
    XCTAssertNil(v1Decoded.clips)
    XCTAssertNil(v1Decoded.tracks)
    XCTAssertNil(v1Decoded.groups)
  }

  func testSavePreservesSingleAssetV2Edits() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let storage = ProjectStorageService(base: base, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    let (created, folder) = try await storage.create(layout: .init())
    let sourceURL = folder.appendingPathComponent(created.media)
    try Data("fake-mov".utf8).write(to: sourceURL)

    let sourceAsset = makeAsset(
      id: assetID1,
      kind: "screen_camera",
      label: "Primary Recording",
      relativeMediaPath: created.media,
      mediaDurationMs: 5000,
      origin: "recorded"
    )
    let customClip = TimelineClip(
      id: clipID1,
      assetId: assetID1,
      trackId: screenTrackID,
      sourceRole: "screen",
      sourceStartMs: 250,
      sourceEndMs: 1750,
      timelineStartMs: 0,
      timelineEndMs: 1500,
      label: "Custom Intro",
      groupId: groupID1,
      muted: true,
      volume: 0.5,
      fitMode: "fit",
      layerOverride: nil,
      placeholder: false
    )
    let group = ClipGroup(id: groupID1, name: "Intro Group", clipIds: [clipID1], createdAt: 1_700_000_000)
    var v2 = created
    v2.status = "ready"
    v2.duration = 5000
    v2.editedDuration = 1500
    v2.edit.ranges = [[0, 5000]]
    v2.assets = [sourceAsset]
    v2.tracks = testTracks
    v2.clips = [customClip]
    v2.groups = [group]
    try await storage.saveProject(v2, id: v2.id)

    var nextEdit = v2.edit
    nextEdit.layout.color = "112233"
    nextEdit.ranges = [[0, 2000]]
    try await storage.save(v2.id, edit: nextEdit)

    let saved = try ProjectStorageService.read(folder)
    XCTAssertEqual(saved.version, 3)
    XCTAssertEqual(saved.edit.layout.color, "112233")
    XCTAssertEqual(saved.clips.count, 1)
    XCTAssertEqual(saved.clips[0].label, "Custom Intro")
    XCTAssertTrue(saved.clips[0].muted)
    XCTAssertEqual(saved.clips[0].sourceStartMs, 250)
    XCTAssertEqual(saved.clips[0].sourceEndMs, 1750)
    XCTAssertEqual(saved.groups.count, 1)
    XCTAssertEqual(saved.groups[0].name, "Intro Group")

    // Deleting all clips while retaining the asset must NOT resurrect clips on save(_:edit:).
    var emptyTimeline = saved
    emptyTimeline.clips = []
    emptyTimeline.groups = []
    try await storage.saveProject(emptyTimeline, id: v2.id)
    nextEdit.layout.color = "445566"
    try await storage.save(v2.id, edit: nextEdit)
    let afterEmptySave = try ProjectStorageService.read(folder)
    XCTAssertEqual(afterEmptySave.assets.count, 1)
    XCTAssertTrue(afterEmptySave.clips.isEmpty)
    XCTAssertEqual(afterEmptySave.edit.layout.color, "445566")
  }

  // MARK: - Shared track fixtures

  private func fixtureCases(_ name: String) throws -> [[String: Any]] {
    let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "json"))
    let root = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
    return try XCTUnwrap(root?["cases"] as? [[String: Any]])
  }

  private func decodeList<T: Decodable>(_ value: Any?, as type: T.Type) throws -> [T] {
    try JSONDecoder().decode([T].self, from: JSONSerialization.data(withJSONObject: XCTUnwrap(value)))
  }

  func testStackingFixtures() throws {
    let cases = try fixtureCases("track_stacking")
    XCTAssertFalse(cases.isEmpty)
    for item in cases {
      let name = item["name"] as? String ?? ""
      let tracks = try decodeList(item["tracks"], as: TimelineTrack.self)
      let clips = try decodeList(item["clips"], as: TimelineClip.self)
      XCTAssertNoThrow(try TrackRules.validate(tracks, clips), name)
      for moment in try XCTUnwrap(item["expect"] as? [[String: Any]]) {
        let ms = try XCTUnwrap(moment["timeMs"] as? Int64)
        XCTAssertEqual(TrackRules.pictureClips(tracks, clips, at: ms).map(\.id),
                       moment["backToFront"] as? [String], "\(name) at \(ms)")
      }
      XCTAssertEqual(Set(TrackRules.audibleClips(tracks, clips).map(\.id)),
                     Set(try XCTUnwrap(item["audible"] as? [String])), name)
    }
  }

  /// A v2 project file around a fixture's clips and layout.
  private func v2File(_ input: [String: Any]) throws -> Data {
    let asset = makeAsset(id: "00000000-0000-4000-8000-000000000900", mediaDurationMs: 1_000_000)
    let shell = MovieProject(id: projID, name: "Old", media: "", status: "ready")
    var file = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(shell)) as? [String: Any])
    var edit = try XCTUnwrap(file["edit"] as? [String: Any])
    edit.merge(try XCTUnwrap(input["edit"] as? [String: Any])) { _, new in new }
    file.merge(input) { _, new in new }
    file["edit"] = edit
    file["tracks"] = nil
    file["assets"] = [try JSONSerialization.jsonObject(with: JSONEncoder().encode(asset))]
    return try JSONSerialization.data(withJSONObject: file)
  }

  func testMigrationFixtures() throws {
    let cases = try fixtureCases("track_migration")
    XCTAssertFalse(cases.isEmpty)
    for item in cases {
      let name = item["name"] as? String ?? ""
      let project = try MovieProject.decode(v2File(XCTUnwrap(item["input"] as? [String: Any])))
      XCTAssertEqual(project.version, 3, name)
      XCTAssertEqual(project.tracks, try decodeList(item["tracks"], as: TimelineTrack.self), name)
      XCTAssertEqual(project.clips, try decodeList(item["clips"], as: TimelineClip.self), name)
      // Opening the saved v3 file changes nothing more.
      let again = try MovieProject.decode(JSONEncoder().encode(project))
      XCTAssertEqual(again.tracks, project.tracks, name)
      XCTAssertEqual(again.clips, project.clips, name)
    }
  }

  func testV2FileIsBackedUpOnceAndNewerIsRefused() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let fm = FileManager.default
    let storage = ProjectStorageService(base: base, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    let (created, folder) = try await storage.createEmptyProject(name: "Old")
    var input = try XCTUnwrap(try fixtureCases("track_migration").first?["input"] as? [String: Any])
    input["id"] = created.id
    let original = try v2File(input)
    let projectURL = folder.appendingPathComponent("project.json")
    try original.write(to: projectURL)
    func savedVersion() throws -> Int? {
      (try JSONSerialization.jsonObject(with: Data(contentsOf: projectURL)) as? [String: Any])?["version"] as? Int
    }

    // Opening does not write.
    var project = try await storage.load(created.id).0
    let backup = folder.appendingPathComponent("Backups/v2-before-v3.json")
    XCTAssertEqual(try Data(contentsOf: projectURL), original)
    XCTAssertFalse(fm.fileExists(atPath: backup.path))

    try await storage.saveProject(project, id: created.id)
    XCTAssertEqual(try savedVersion(), 3)
    XCTAssertEqual(try Data(contentsOf: backup), original)
    let previous = folder.appendingPathComponent("Backups/previous.json")
    XCTAssertEqual(try Data(contentsOf: previous), original)

    // Recover restores the v2 backup, migrated.
    try Data("broken".utf8).write(to: projectURL)
    _ = try await storage.manage(created.id, action: .recover, name: "")
    XCTAssertEqual(try ProjectStorageService.read(folder).clips, project.clips)

    project.name = "Second save"
    try await storage.saveProject(project, id: created.id)
    XCTAssertEqual(try Data(contentsOf: backup), original)

    var newer = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as? [String: Any])
    newer["version"] = 4
    let newerData = try JSONSerialization.data(withJSONObject: newer)
    XCTAssertThrowsError(try MovieProject.decode(newerData))
    try newerData.write(to: projectURL)
    do {
      _ = try await storage.manage(created.id, action: .recover, name: "")
      XCTFail("Recover must not replace a newer project")
    } catch let error as MediaFailure {
      XCTAssertEqual(error.localizedDescription, "Newer project version. Update RECedit.")
    }
    XCTAssertEqual(try Data(contentsOf: projectURL), newerData)
  }

  func testWebcamTakeInOldProjectStaysFullScreen() throws {
    var file = try XCTUnwrap(JSONSerialization.jsonObject(with: v2File(
      XCTUnwrap(try fixtureCases("track_migration").first?["input"] as? [String: Any]))) as? [String: Any])
    var assets = try XCTUnwrap(file["assets"] as? [[String: Any]])
    assets[0]["kind"] = "camera_only"
    file["assets"] = assets
    let project = try MovieProject.decode(JSONSerialization.data(withJSONObject: file))
    let clip = try XCTUnwrap(project.clips.first { $0.sourceRole == "camera" })
    let track = project.tracks.first { $0.id == clip.trackId }
    let frame = try XCTUnwrap(TrackRules.frame(of: clip, on: track))
    XCTAssertEqual([frame.x, frame.y, frame.width, frame.height], [0, 0, 1920, 1080])
    XCTAssertTrue(frame.fill)
  }

  func testTrackValidation() throws {
    var tracks = testTracks
    tracks.append(TimelineTrack(id: UUID().uuidString, kind: "audio", name: "Mic"))
    XCTAssertNoThrow(try TrackRules.validate(tracks, [makeClip(trackId: screenTrackID.uppercased())]))
    func expect(_ message: String, _ change: (inout [TimelineTrack], inout [TimelineClip]) -> Void) {
      var changedTracks = tracks
      var clips = [makeClip()]
      change(&changedTracks, &clips)
      XCTAssertThrowsError(try TrackRules.validate(changedTracks, clips)) {
        XCTAssertTrue($0.localizedDescription.contains(message), $0.localizedDescription)
      }
    }
    expect("Duplicate track id") { tracks, _ in tracks[1].id = tracks[0].id }
    expect("Video tracks must be above") { tracks, _ in tracks.swapAt(2, 3) }
    expect("Track name must be") { tracks, _ in tracks[0].name = "  " }
    expect("Track height must be") { tracks, _ in tracks[0].height = 10 }
    expect("Invalid track color") { tracks, _ in tracks[0].color = "red" }
    expect("Invalid track frame") { tracks, _ in tracks[3].frame = LayerStyle(x: 0, y: 0, width: 9, height: 9) }
    expect("references missing track") { _, clips in clips[0].trackId = UUID().uuidString }
    expect("does not match track kind") { _, clips in clips[0].sourceRole = "audio" }
    expect("Too many tracks") { tracks, _ in
      for n in 0..<50 { tracks.insert(TimelineTrack(id: UUID().uuidString, kind: "video", name: "\(n)"), at: 0) }
    }
  }
}

// MARK: - Phone camera link

private extension Data {
  init(hex: String) {
    self.init(stride(from: 0, to: hex.count, by: 2).map {
      let start = hex.index(hex.startIndex, offsetBy: $0)
      return UInt8(hex[start..<hex.index(start, offsetBy: 2)], radix: 16)!
    })
  }
  var hex: String { map { String(format: "%02x", $0) }.joined() }
}

/// One direction of an in-memory connection.
private final class Pipe {
  private let lock = NSLock()
  private var data = Data()
  private var ended = false
  private var reader: (count: Int, done: (Data?) -> Void)?

  func write(_ more: Data) { lock.withLock { if !ended { data.append(more) } }; deliver() }
  func end() { lock.withLock { ended = true }; deliver() }
  func read(_ count: Int, _ done: @escaping (Data?) -> Void) { lock.withLock { reader = (count, done) }; deliver() }

  private func deliver() {
    let ready: (() -> Void)? = lock.withLock {
      guard let next = reader, data.count >= next.count || ended else { return nil }
      reader = nil
      guard data.count >= next.count else { return { next.done(nil) } }
      let part = Data(data.prefix(next.count))
      data = Data(data.dropFirst(next.count))
      return { next.done(part) }
    }
    ready?()
  }
}

/// Plays the phone's part. The app sandbox allows no outgoing connection, so the bytes
/// go straight to the link; the port itself is checked with a real phone.
private final class FakePhone: PhoneConnection {
  private let link: PhoneLink
  private let toMac = Pipe(), toPhone = Pipe()
  private var queue = DispatchQueue.main
  var session: Data
  var key: Data
  private(set) var comeback: (session: Data, key: Data)?
  var version: UInt8 = 1
  var outgoing: PhoneLinkCipher!
  var incoming: PhoneLinkCipher!

  init(_ link: PhoneLink, code: String) {
    self.link = link
    var items: [String: String] = [:]
    for pair in code.split(separator: "?")[1].split(separator: "&") {
      let parts = pair.split(separator: "=", maxSplits: 1)
      items[String(parts[0])] = String(parts[1])
    }
    session = Data(hex: items["s"]!)
    let text = items["k"]!.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    key = Data(base64Encoded: text + "=")!
  }

  // The Mac's end.
  func start(on queue: DispatchQueue, failed: @escaping () -> Void) { self.queue = queue }
  func read(_ count: Int, _ done: @escaping (Data?) -> Void) {
    toMac.read(count) { data in self.queue.async { done(data) } }
  }
  func write(_ data: Data) { toPhone.write(data) }
  func finish() { cancel() }
  func cancel() { toPhone.end(); toMac.end() }

  // The phone's end.
  func open() { link.join(self) }
  func raw(_ data: Data) { toMac.write(data) }

  /// Nil when the Mac closed the connection.
  func read() async -> Data? {
    func bytes(_ count: Int) async -> Data? {
      await withCheckedContinuation { reply in toPhone.read(count) { reply.resume(returning: $0) } }
    }
    guard let header = await bytes(4) else { return nil }
    return await bytes(header.reduce(0) { $0 << 8 | Int($1) })
  }

  func greet() async -> Data? {
    let random = PhoneLink.random(16)
    raw(PhoneLinkProtocol.packet(PhoneLinkProtocol.magic + Data([version]) + session + random))
    guard let reply = await read(), reply.count == 21 else { return nil }
    let keys = PhoneLinkProtocol.keys(qrKey: key, session: session, phoneRandom: random,
                                      laptopRandom: Data(reply.suffix(16)))
    comeback = PhoneLinkProtocol.comeback(qrKey: key, session: session, phoneRandom: random,
                                          laptopRandom: Data(reply.suffix(16)))
    outgoing = PhoneLinkCipher(key: keys.phone)
    incoming = PhoneLinkCipher(key: keys.laptop)
    return reply
  }

  func send(_ message: PhoneMessage) throws { raw(PhoneLinkProtocol.packet(try outgoing.seal(message.data))) }

  func receive() async throws -> PhoneMessage? {
    guard let packet = await read() else { return nil }
    return try PhoneMessage.parse(try incoming.open(packet))
  }

  func pair(_ name: String = "Test phone") async throws -> Bool {
    open()
    guard await greet() != nil else { return false }
    try send(.hello(name))
    guard case .hello = try await receive() else { return false }
    return true
  }
}

final class PhoneLinkTests: XCTestCase {
  private func cases(_ kind: String) throws -> [[String: Any]] {
    let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "phone_link_v1", withExtension: "json"))
    let root = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
    let found = try XCTUnwrap(root?["cases"] as? [[String: Any]]).filter { $0["kind"] as? String == kind }
    XCTAssertFalse(found.isEmpty, kind)
    return found
  }

  private func waitFor(_ link: PhoneLink, _ state: PhoneLinkState, seconds: Double = 3) async -> Bool {
    for _ in 0..<Int(seconds * 50) {
      if link.status.state == state { return true }
      try? await Task.sleep(for: .milliseconds(20))
    }
    return false
  }

  func testSharedKeysAndSealedPackets() throws {
    for item in try cases("keys") {
      func data(_ name: String) -> Data { Data(hex: item[name] as! String) }
      let keys = PhoneLinkProtocol.keys(qrKey: data("key"), session: data("session"),
                                        phoneRandom: data("phoneRandom"), laptopRandom: data("laptopRandom"))
      XCTAssertEqual(keys.phone.withUnsafeBytes { Data($0) }, data("phoneKey"))
      XCTAssertEqual(keys.laptop.withUnsafeBytes { Data($0) }, data("laptopKey"))
    }
    for item in try cases("comeback") {
      func data(_ name: String) -> Data { Data(hex: item[name] as! String) }
      let next = PhoneLinkProtocol.comeback(qrKey: data("key"), session: data("session"),
                                            phoneRandom: data("phoneRandom"), laptopRandom: data("laptopRandom"))
      XCTAssertEqual(next.session, data("newSession"))
      XCTAssertEqual(next.key, data("newKey"))
    }
    for item in try cases("seal") {
      let key = SymmetricKey(data: Data(hex: item["key"] as! String))
      let counter = (item["counter"] as! NSNumber).uint64Value
      let plain = Data(hex: item["plain"] as! String), sealed = Data(hex: item["sealed"] as! String)
      var cipher = PhoneLinkCipher(key: key, counter: counter)
      XCTAssertEqual(try cipher.seal(plain), sealed)
      XCTAssertEqual(cipher.counter, counter + 1)
      var reader = PhoneLinkCipher(key: key, counter: counter)
      XCTAssertEqual(try reader.open(sealed), plain)
      // The same packet again, and a changed one, are refused.
      XCTAssertThrowsError(try reader.open(sealed))
      var damaged = sealed
      damaged[0] ^= 1
      var other = PhoneLinkCipher(key: key, counter: counter)
      XCTAssertThrowsError(try other.open(damaged))
    }
  }

  func testSharedMessages() throws {
    for item in try cases("message") {
      let name = item["name"] as! String, data = Data(hex: item["hex"] as! String)
      func number(_ key: String) -> Int64 { (item[key] as! NSNumber).int64Value }
      let expected: PhoneMessage?
      switch item["type"] as! String {
      case "hello": expected = .hello(item["text"] as! String)
      case "config":
        expected = .config(width: Int(number("width")), height: Int(number("height")), rotation: Int(number("rotation")),
                           sps: Data(hex: item["sps"] as! String), pps: Data(hex: item["pps"] as! String))
      case "video":
        expected = .video(number: UInt32(number("number")), captureUs: number("captureUs"),
                          key: item["key"] as! Bool, data: Data(hex: item["data"] as! String))
      case "ping": expected = .ping(sentUs: number("sentUs"))
      case "pong": expected = .pong(sentUs: number("sentUs"), phoneUs: number("phoneUs"))
      case "control": expected = .control(op: UInt8(number("op")), value: UInt32(number("value")))
      case "bye": expected = .bye
      default: expected = nil
      }
      XCTAssertEqual(try PhoneMessage.parse(data), expected, name)
      if let expected { XCTAssertEqual(expected.data.hex, data.hex, name) }
    }
    for item in try cases("badMessage") {
      XCTAssertThrowsError(try PhoneMessage.parse(Data(hex: item["hex"] as! String)), item["name"] as! String)
    }
  }

  func testSharedClock() throws {
    for item in try cases("clock") {
      var clock = PhoneClock()
      XCTAssertNil(clock.laptopUs(1))
      for sample in item["samples"] as! [[NSNumber]] {
        clock.add(sentUs: sample[0].int64Value, phoneUs: sample[1].int64Value, receivedUs: sample[2].int64Value)
      }
      XCTAssertEqual(clock.laptopUs((item["phoneUs"] as! NSNumber).int64Value),
                     (item["laptopUs"] as! NSNumber).int64Value, item["name"] as! String)
    }
  }

  func testOnePhonePairsThenThePortCloses() async throws {
    let link = PhoneLink()
    let offer = try await link.startPairing(hosts: ["127.0.0.1"])
    let code = try XCTUnwrap(offer.code)
    XCTAssertEqual(offer.state, .waiting)
    XCTAssertNil(link.camera)
    let phone = FakePhone(link, code: code)
    let paired = try await phone.pair()
    XCTAssertTrue(paired)
    XCTAssertEqual(link.status.state, .connected)
    XCTAssertEqual(link.camera?.name, "Test phone")
    XCTAssertTrue(PhoneLink.isPhone(link.camera?.id ?? ""))

    let second = FakePhone(link, code: code)
    let secondPaired = try await second.pair()
    XCTAssertFalse(secondPaired)
    XCTAssertEqual(link.camera?.name, "Test phone")

    try phone.send(.bye)
    let lost = await waitFor(link, .lost)
    XCTAssertTrue(lost)
    XCTAssertNil(link.camera)
    await link.disconnect()
  }

  func testADroppedPhoneComesBackWithoutTheCode() async throws {
    let link = PhoneLink()
    let code = try await link.startPairing(hosts: ["127.0.0.1"]).code!
    let phone = FakePhone(link, code: code)
    let paired = try await phone.pair()
    XCTAssertTrue(paired)
    let camera = link.camera?.id
    let comeback = try XCTUnwrap(phone.comeback)
    for round in 1...2 {
      // The connection breaks without a goodbye.
      if round == 1 { phone.cancel() }
      let waiting = await waitFor(link, .reconnecting)
      XCTAssertTrue(waiting)
      XCTAssertEqual(link.camera?.id, camera)

      // Somebody with a picture of the code cannot take the phone's place.
      let stranger = FakePhone(link, code: code)
      let strangerPaired = try await stranger.pair()
      XCTAssertFalse(strangerPaired)
      XCTAssertEqual(link.status.state, .reconnecting)

      let back = FakePhone(link, code: code)
      (back.session, back.key) = comeback
      let returned = try await back.pair("Other name")
      XCTAssertTrue(returned)
      XCTAssertEqual(link.status.state, .connected)
      XCTAssertEqual(link.camera?.id, camera)
      XCTAssertEqual(link.camera?.name, "Test phone")
      if round == 1 { back.cancel() } else { try back.send(.bye) }
    }
    // A goodbye is final.
    let lost = await waitFor(link, .lost)
    XCTAssertTrue(lost)
    let late = FakePhone(link, code: code)
    (late.session, late.key) = comeback
    let latePaired = try await late.pair()
    XCTAssertFalse(latePaired)
    await link.disconnect()
  }

  func testStrangersAreRefusedAndTheRealPhoneStillConnects() async throws {
    let link = PhoneLink()
    let code = try await link.startPairing(hosts: ["127.0.0.1"]).code!

    let wrongKey = FakePhone(link, code: code)
    wrongKey.key = PhoneLink.random(32)
    let wrongKeyPaired = try await wrongKey.pair()
    XCTAssertFalse(wrongKeyPaired)

    let noise = FakePhone(link, code: code)
    noise.open()
    noise.raw(Data(repeating: 0xff, count: 400))
    let answer = await noise.read()
    XCTAssertNil(answer)

    let newer = FakePhone(link, code: code)
    newer.version = 2
    newer.open()
    let reply = await newer.greet()
    XCTAssertEqual(reply?[4], 1)
    XCTAssertEqual(link.status.message, "Update RECedit on this Mac, then scan again.")

    XCTAssertEqual(link.status.state, .waiting)
    let phone = FakePhone(link, code: code)
    let paired = try await phone.pair()
    XCTAssertTrue(paired)
    await link.disconnect()
    XCTAssertEqual(link.status.state, .idle)
  }

  func testOldCodesAndSilentPhones() async throws {
    let short = PhoneLink(lifetime: 0.2)
    let old = try await short.startPairing(hosts: ["127.0.0.1"]).code!
    let expired = await waitFor(short, .expired)
    XCTAssertTrue(expired)
    let late = try await FakePhone(short, code: old).pair()
    XCTAssertFalse(late)

    let link = PhoneLink(silence: 0.5, patience: 0.5)
    let first = try await link.startPairing(hosts: ["127.0.0.1"]).code!
    let next = try await link.startPairing(hosts: ["127.0.0.1"]).code!
    let replaced = try await FakePhone(link, code: first).pair()
    XCTAssertFalse(replaced)
    let phone = FakePhone(link, code: next)
    let paired = try await phone.pair()
    XCTAssertTrue(paired)
    // It never answers a ping, as when Wi-Fi drops, and does not come back.
    let waiting = await waitFor(link, .reconnecting)
    XCTAssertTrue(waiting)
    XCTAssertNotNil(link.camera)
    let lost = await waitFor(link, .lost)
    XCTAssertTrue(lost)
    do {
      _ = try await link.startPairing(hosts: [])
      XCTFail("Pairing needs a network")
    } catch { XCTAssertTrue(error.localizedDescription.contains("not on a network")) }
  }

  /// Encodes real H.264, sends it as the phone would and checks the preview gets it upright.
  func testPhonePictureReachesThePreviewUpright() async throws {
    let clip = try await Self.h264(width: 320, height: 160, frames: 45)
    let link = PhoneLink()
    let phone = FakePhone(link, code: try await link.startPairing(hosts: ["127.0.0.1"]).code!)
    let paired = try await phone.pair("Turned phone")
    XCTAssertTrue(paired)
    let frames = try FrameSynchronizer(cameraOnly: true)
    link.source.attach(frames)
    try phone.send(.config(width: 320, height: 160, rotation: 90, sps: clip.sps, pps: clip.pps))
    for (index, frame) in clip.frames.enumerated() {
      try phone.send(.video(number: UInt32(index), captureUs: 0, key: frame.key, data: frame.data))
    }
    var image: CVPixelBuffer?
    for _ in 0..<150 where image == nil {
      image = frames.latestCamera
      try await Task.sleep(for: .milliseconds(20))
    }
    let picture = try XCTUnwrap(image)
    XCTAssertEqual(CVPixelBufferGetWidth(picture), 160)
    XCTAssertEqual(CVPixelBufferGetHeight(picture), 320)
    // The clip is white on its left half. Turned clockwise, left becomes top.
    CVPixelBufferLockBaseAddress(picture, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
    let base = CVPixelBufferGetBaseAddressOfPlane(picture, 0)!.assumingMemoryBound(to: UInt8.self)
    let row = CVPixelBufferGetBytesPerRowOfPlane(picture, 0)
    XCTAssertGreaterThan(base[40 * row + 80], 180)
    XCTAssertLessThan(base[280 * row + 80], 60)
    await link.disconnect()
  }

  private static func h264(width: Int, height: Int, frames count: Int) async throws
    -> (sps: Data, pps: Data, frames: [(key: Bool, data: Data)]) {
    var session: VTCompressionSession?
    VTCompressionSessionCreate(allocator: nil, width: Int32(width), height: Int32(height),
                               codecType: kCMVideoCodecType_H264, encoderSpecification: nil,
                               imageBufferAttributes: nil, compressedDataAllocator: nil,
                               outputCallback: nil, refcon: nil, compressionSessionOut: &session)
    let encoder = try XCTUnwrap(session)
    VTSessionSetProperty(encoder, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                        [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
    let image = try XCTUnwrap(buffer)
    CVPixelBufferLockBaseAddress(image, [])
    let row = CVPixelBufferGetBytesPerRow(image)
    for y in 0..<height {
      memset(CVPixelBufferGetBaseAddress(image)! + y * row, 0, width * 4)
      memset(CVPixelBufferGetBaseAddress(image)! + y * row, 255, width * 2)
    }
    CVPixelBufferUnlockBaseAddress(image, [])
    let lock = NSLock()
    var samples: [CMSampleBuffer] = []
    for index in 0..<count {
      VTCompressionSessionEncodeFrame(
        encoder, imageBuffer: image, presentationTimeStamp: CMTime(value: CMTimeValue(index), timescale: 30),
        duration: .invalid, frameProperties: nil, infoFlagsOut: nil
      ) { _, _, sample in
        if let sample { lock.withLock { samples.append(sample) } }
      }
    }
    VTCompressionSessionCompleteFrames(encoder, untilPresentationTimeStamp: .invalid)
    let format = try XCTUnwrap(samples.first?.formatDescription)
    func parameter(_ index: Int) -> Data {
      var pointer: UnsafePointer<UInt8>?
      var size = 0
      CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
        format, parameterSetIndex: index, parameterSetPointerOut: &pointer, parameterSetSizeOut: &size,
        parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
      return Data(bytes: pointer!, count: size)
    }
    return (parameter(0), parameter(1), try samples.enumerated().map { index, sample in
      (index == 0, try XCTUnwrap(sample.dataBuffer).dataBytes())
    })
  }
}
