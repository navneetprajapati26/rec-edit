import AVFoundation
import FlutterMacOS
import Testing
@testable import RECedit

private final class SilentRegistry: NSObject, FlutterTextureRegistry {
  func register(_ texture: FlutterTexture) -> Int64 { 1 }
  func textureFrameAvailable(_ textureId: Int64) {}
  func unregisterTexture(_ textureId: Int64) {}
}

/// Import folder, audio assets, export folder and loudness.
struct ImportExportTests {
  private let fm = FileManager.default

  private func temporaryFolder() throws -> URL {
    let url = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  private func storage(_ base: URL) -> ProjectStorageService {
    ProjectStorageService(base: base.appendingPathComponent("Library"), defaults: UserDefaults(suiteName: UUID().uuidString)!)
  }

  /// Writes a tone. The file type follows the extension.
  private func writeTone(_ url: URL, seconds: Double, amplitude: Float = 0.1, frequency: Double = 997,
                         rate: Double = 48000, channels: AVAudioChannelCount = 2) throws {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels))
    var settings = format.settings
    if url.pathExtension == "m4a" {
      settings = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: Int(channels)]
    } else {
      settings[AVLinearPCMIsNonInterleaved] = false
    }
    let file = try AVAudioFile(forWriting: url, settings: settings)
    let frames = AVAudioFrameCount(seconds * rate)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames))
    buffer.frameLength = frames
    for channel in 0..<Int(channels) {
      let samples = try #require(buffer.floatChannelData)[channel]
      for i in 0..<Int(frames) { samples[i] = amplitude * Float(sin(2 * .pi * frequency * Double(i) / rate)) }
    }
    try file.write(from: buffer)
  }

  /// Every sound of a file, mixed to interleaved stereo at 48 kHz.
  private func samples(_ url: URL) async throws -> [Float] {
    let asset = AVURLAsset(url: url)
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderAudioMixOutput(audioTracks: try await asset.loadTracks(withMediaType: .audio), audioSettings: [
      AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2,
      AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
      AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
    ])
    reader.add(output)
    #expect(reader.startReading())
    var result: [Float] = []
    while let sample = output.copyNextSampleBuffer() {
      guard let data = try sample.dataBuffer?.dataBytes() else { continue }
      data.withUnsafeBytes { result.append(contentsOf: $0.bindMemory(to: Float.self)) }
    }
    return result
  }

  private func level(_ samples: [Float], from start: Double, to end: Double) throws -> Double {
    let range = Int(start * 48000) * 2..<Int(end * 48000) * 2
    try #require(samples.count >= range.upperBound)
    return sqrt(samples[range].reduce(0) { $0 + Double($1) * Double($1) } / Double(range.count))
  }

  private func loudness(_ samples: [Float]) -> LoudnessMeter {
    var meter = LoudnessMeter()
    samples.withUnsafeBufferPointer { meter.add($0) }
    return meter
  }

  private func audioClip(_ asset: ProjectAsset, _ track: TimelineTrack, at start: Int64, for length: Int64,
                         volume: Double = 1) -> TimelineClip {
    TimelineClip(id: UUID().uuidString, assetId: asset.id, trackId: track.id, sourceRole: "audio",
                 sourceStartMs: 0, sourceEndMs: length, timelineStartMs: start, timelineEndMs: start + length,
                 muted: false, volume: volume, fitMode: "fit", placeholder: false)
  }

  /// A project with a placeholder picture, and sounds from audio files on two tracks.
  private func soundProject(_ storage: ProjectStorageService, _ base: URL, amplitude: Float = 0.1) async throws
    -> (project: MovieProject, folder: URL) {
    let (created, folder) = try await storage.createEmptyProject(name: "Sound")
    let first = base.appendingPathComponent("first.wav")
    let second = base.appendingPathComponent("second.m4a")
    try writeTone(first, seconds: 2, amplitude: amplitude)
    try writeTone(second, seconds: 2, amplitude: amplitude, rate: 44100, channels: 1)
    let a = try await storage.importAsset(created.id, from: first)
    let b = try await storage.importAsset(created.id, from: second)
    let slot = try await storage.createAiPlaceholder(created.id, label: "Slot", durationMs: 4000, width: 1280, height: 720)
    var project = try await storage.load(created.id).0
    let picture = TimelineTrack(id: UUID().uuidString, kind: "video", name: "Picture")
    let voice = TimelineTrack(id: UUID().uuidString, kind: "audio", name: "Voice")
    let music = TimelineTrack(id: UUID().uuidString, kind: "audio", name: "Music")
    project.tracks = [picture, voice, music]
    project.clips = [
      TimelineClip(id: UUID().uuidString, assetId: slot.id, trackId: picture.id, sourceRole: "video",
                   sourceStartMs: 0, sourceEndMs: 4000, timelineStartMs: 0, timelineEndMs: 4000,
                   muted: true, volume: 0, fitMode: "fit", placeholder: true),
      audioClip(a, voice, at: 0, for: 1500),
      audioClip(b, music, at: 2000, for: 1500, volume: 0.5),
    ]
    try await storage.saveProject(project, id: project.id)
    return (try await storage.load(project.id).0, folder)
  }

  private let settings = ExportOptions(height: 720, fps: 30, hevc: false, mbps: 4)

  // MARK: - Folders

  @Test func importFolderListsOnlyVisibleMediaNearby() throws {
    let root = try temporaryFolder()
    let outside = try temporaryFolder()
    defer { for url in [root, outside] { try? fm.removeItem(at: url) } }
    func add(_ path: String) throws {
      let url = root.appendingPathComponent(path)
      try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data("x".utf8).write(to: url)
    }
    for path in ["a.mp4", "b/voice.MP3", "b/c/d/photo.png", "b/c/d/e/deep.mp4", "notes.txt", ".hidden.mp4",
                 ".secret/x.mp4", "Library.photoslibrary/inside.png", "odd\\name.mp4"] { try add(path) }
    try Data("x".utf8).write(to: outside.appendingPathComponent("private.mp4"))
    try fm.createSymbolicLink(at: root.appendingPathComponent("link.mp4"),
                              withDestinationURL: outside.appendingPathComponent("private.mp4"))
    try fm.createSymbolicLink(at: root.appendingPathComponent("linked"), withDestinationURL: outside)

    let files = MediaFolderStore.files(in: root)
    #expect(Dictionary(uniqueKeysWithValues: files.map { ($0.path, $0.kind) })
      == ["a.mp4": "video", "b/voice.MP3": "audio", "b/c/d/photo.png": "image"])
    #expect(files.allSatisfy { $0.bytes == 1 && $0.modifiedMs > 0 })

    for n in 0..<510 { try add("many/\(n).wav") }
    #expect(MediaFolderStore.files(in: root).count == 500)
  }

  @Test func importFolderPathsCannotLeaveTheFolder() throws {
    let base = try temporaryFolder()
    defer { try? fm.removeItem(at: base) }
    let root = base.appendingPathComponent("root")
    // The name starts with the name of the approved folder.
    let sibling = base.appendingPathComponent("root-private")
    for folder in [root.appendingPathComponent("sub/real"), sibling] {
      try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    for file in ["root/sub/real/ok.mp4", "root/.hidden.mp4", "root-private/secret.mp4"] {
      try Data("x".utf8).write(to: base.appendingPathComponent(file))
    }
    try fm.createSymbolicLink(at: root.appendingPathComponent("file.mp4"),
                              withDestinationURL: sibling.appendingPathComponent("secret.mp4"))
    try fm.createSymbolicLink(at: root.appendingPathComponent("folder"), withDestinationURL: sibling)
    // A link that stays inside is refused too.
    try fm.createSymbolicLink(at: root.appendingPathComponent("inner"),
                              withDestinationURL: root.appendingPathComponent("sub/real"))

    let good = try MediaFolderStore.resolve("sub/real/ok.mp4", in: root)
    #expect(try Data(contentsOf: good) == Data("x".utf8))
    for path in ["", "/", "/etc/passwd", sibling.appendingPathComponent("secret.mp4").path,
                 "../root-private/secret.mp4", "sub/../../root-private/secret.mp4", "sub/../sub/real/ok.mp4",
                 "..", ".", "./sub/real/ok.mp4", "sub//real/ok.mp4", "sub/real/ok.mp4/", "sub\\real\\ok.mp4",
                 "..\\root-private\\secret.mp4", "sub/real/ok.mp4\0.png", ".hidden.mp4", "file.mp4",
                 "folder/secret.mp4", "inner/ok.mp4", "sub/real", "missing.mp4", "~/secret.mp4"] {
      #expect(throws: (any Error).self, "\(path)") { try MediaFolderStore.resolve(path, in: root) }
    }
  }

  @Test func approvedFoldersAreRememberedAndCanBeForgotten() async throws {
    let base = try temporaryFolder()
    defer { try? fm.removeItem(at: base) }
    let suite = UUID().uuidString
    let store = MediaFolderStore(defaults: UserDefaults(suiteName: suite)!)
    #expect(await store.info(.imports) == nil)
    await #expect(throws: MediaFailure.self) { try await store.open(.exports) }

    let folder = base.appendingPathComponent("Clips")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    try await store.save(.imports, folder)
    // A new store reads the same settings, as after a restart.
    let reopened = MediaFolderStore(defaults: UserDefaults(suiteName: suite)!)
    #expect(await reopened.info(.imports) == MediaFolderInfo(name: "Clips", available: true))
    #expect(await reopened.info(.exports) == nil)
    let access = try await reopened.open(.imports)
    #expect(access.url.resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path)

    try fm.removeItem(at: folder)
    #expect(await reopened.info(.imports) == MediaFolderInfo(name: "Clips", available: false))
    await #expect(throws: MediaFailure.self) { try await reopened.open(.imports) }
    reopened.forget(.imports)
    #expect(await reopened.info(.imports) == nil)

    // A bookmark that cannot be resolved, as when its disk is not connected.
    let defaults = UserDefaults(suiteName: suite)!
    for (key, folder) in [("importFolder", MediaFolder.imports), ("exportFolder", .exports)] {
      defaults.set(["bookmark": Data("gone".utf8), "name": "Disk"], forKey: key)
      #expect(await reopened.info(folder) == MediaFolderInfo(name: "Disk", available: false))
    }
  }

  @Test func exportNamesAreSafeAndNeverReplaceAFile() throws {
    let names = ["My video": "My video", "../../etc/passwd": "-..-etc-passwd", "..hidden": "hidden", "a/b:c\\d": "a-b-c-d",
                 "": "Export", " . ": "Export", "movie.mp4": "movie", "v1.2": "v1.2"]
    for (name, expected) in names { #expect(MediaFolderStore.fileName(name) == expected) }
    #expect(MediaFolderStore.fileName(String(repeating: "é", count: 400)).utf8.count <= 200)

    let base = try temporaryFolder()
    defer { try? fm.removeItem(at: base) }
    let target = base.appendingPathComponent("name.mp4")
    for (index, expected) in ["name.mp4", "name 2.mp4", "name 3.mp4"].enumerated() {
      let file = base.appendingPathComponent("render")
      try Data("\(index)".utf8).write(to: file)
      #expect(try MediaFolderStore.moveWithoutReplacing(file, to: target).lastPathComponent == expected)
    }
    #expect(try String(contentsOf: target, encoding: .utf8) == "0")
  }

  // MARK: - Audio assets

  @Test func severalFilesAreImportedAndBadOnesAreReported() async throws {
    let base = try temporaryFolder()
    defer { try? fm.removeItem(at: base) }
    let storage = storage(base)
    let id = try await storage.createEmptyProject(name: "Import").0.id
    let tone = base.appendingPathComponent("tone.wav")
    let voice = base.appendingPathComponent("voice.m4a")
    let broken = base.appendingPathComponent("broken.mp3")
    try writeTone(tone, seconds: 0.5)
    try writeTone(voice, seconds: 0.5, rate: 44100, channels: 1)
    try Data("not sound".utf8).write(to: broken)

    let result = try await storage.importAssets(id, from: [tone, broken, voice])
    #expect(result.assets.map(\.label) == ["tone", "voice"])
    #expect(result.failed == ["broken.mp3"])
    let project = try await storage.load(id).0
    #expect(project.assets == result.assets)
    let files = try fm.contentsOfDirectory(atPath: try await storage.location(id).appendingPathComponent("Media/Assets").path)
    #expect(files.count == 2)
    for asset in project.assets {
      #expect(asset.kind == "audio" && asset.origin == "imported")
      #expect(asset.width == 0 && asset.height == 0 && Array(asset.tracks.keys) == ["audio"])
      #expect(abs(asset.mediaDurationMs - 500) <= 60)
    }
    await #expect(throws: MediaFailure.self) { try await storage.importAssets(id, from: [broken]) }
    #expect(try await storage.load(id).0.assets.count == 2)
  }

  @Test func importsAtTheSameTimeAreAllKept() async throws {
    let base = try temporaryFolder()
    defer { try? fm.removeItem(at: base) }
    let storage = storage(base)
    let id = try await storage.createEmptyProject(name: "Together").0.id
    let tone = base.appendingPathComponent("tone.wav")
    try writeTone(tone, seconds: 0.5)
    try await withThrowingTaskGroup(of: Void.self) { group in
      for _ in 0..<6 { group.addTask { _ = try await storage.importAsset(id, from: tone) } }
      try await group.waitForAll()
    }
    #expect(try await storage.load(id).0.assets.count == 6)
  }

  @Test func audioAssetRulesAreEnforced() async throws {
    let base = try temporaryFolder()
    defer { try? fm.removeItem(at: base) }
    let storage = storage(base)
    let id = try await storage.createEmptyProject(name: "Rules").0.id
    let tone = base.appendingPathComponent("tone.caf")
    try writeTone(tone, seconds: 0.5)
    let asset = try await storage.importAsset(id, from: tone, origin: "ai_generated", label: "Voice", prompt: "Hello")
    #expect(asset.kind == "audio" && asset.origin == "ai_generated" && asset.metadata?.prompt == "Hello")
    let changes: [(inout ProjectAsset) -> Void] = [
      { $0.width = 100 }, { $0.tracks = [:] }, { $0.kind = "imported_video" }, { $0.origin = "recorded" },
      { $0.relativeMediaPath = "Media/Assets/x.mp4" },
    ]
    for change in changes {
      var copy = asset
      change(&copy)
      #expect(throws: MediaFailure.self) { try copy.validate() }
    }

    let cache = MediaCache(storage: storage)
    #expect(try await cache.assetThumbnail(projectId: id, assetId: asset.id, timeMs: 0) == nil)
    // An uncompressed file arrives in long buffers, and every part must still get a peak.
    let peaks = try await cache.assetWaveform(projectId: id, assetId: asset.id)
    #expect(peaks.count > 10 && peaks.dropLast().allSatisfy { $0 > 0.05 })
  }

  @Test func audioUploadsNeedRealSound() async throws {
    let base = try temporaryFolder()
    defer { try? fm.removeItem(at: base) }
    let storage = storage(base)
    let (project, folder) = try await storage.createEmptyProject(name: "Upload")
    let uploads = VisualUploadService(storage: storage)
    func upload(_ data: Data, _ mime: String) async throws -> ProjectAsset {
      let id = try await uploads.begin(projectId: project.id, mimeType: mime, expectedBytes: Int64(data.count), label: "Sound")
      var offset = 0
      while offset < data.count {
        let end = min(data.count, offset + VisualUploadService.maxChunkBytes)
        _ = try await uploads.append(uploadId: id, offset: Int64(offset), data: data.subdata(in: offset..<end))
        offset = end
      }
      return try await uploads.commitAsAsset(uploadId: id, origin: "ai_generated", prompt: nil, scriptBeatRef: nil,
                                             transcriptRef: nil, expectedProjectId: project.id).asset
    }
    for (name, mime) in [("a.wav", "audio/wav"), ("a.m4a", "audio/mp4")] {
      let url = base.appendingPathComponent(name)
      try writeTone(url, seconds: 0.5)
      let asset = try await upload(Data(contentsOf: url), mime)
      #expect(asset.kind == "audio" && asset.relativeMediaPath?.hasSuffix(name.suffix(4)) == true)
    }
    for mime in ["audio/mpeg", "audio/wav", "audio/mp4"] {
      await #expect(throws: MediaFailure.self) { try await upload(Data(repeating: 7, count: 5000), mime) }
    }
    #expect(try ProjectStorageService.read(folder).assets.count == 2)
    #expect(try fm.contentsOfDirectory(atPath: folder.appendingPathComponent("Media/Assets").path).count == 2)
  }

  @Test func audioAssetsAreHeardInTheExport() async throws {
    let base = try temporaryFolder()
    defer { try? fm.removeItem(at: base) }
    let storage = storage(base)
    let (project, folder) = try await soundProject(storage, base)
    let timeline = try await EditComposition.make(project, folder, projectFolder: folder)
    #expect(timeline.audioTracks.count >= 1 && timeline.duration.seconds == 4)
    let url = base.appendingPathComponent("sound.mp4")
    let job = MovieExport()
    try await job.write(timeline, edit: project.edit, options: settings, to: url)
    #expect(job.progress == 1 && job.loudness == nil)
    let sound = try await samples(url)
    let full = 0.1 / 2.0.squareRoot()
    #expect(abs(try level(sound, from: 0.3, to: 1.3) / full - 1) < 0.1)
    #expect(try level(sound, from: 1.65, to: 1.9) < 0.002)
    #expect(abs(try level(sound, from: 2.3, to: 3.3) / full - 0.5) < 0.1)
  }

  @Test @MainActor func soundPlaysUnderPicturesWithoutVideo() async throws {
    let base = try temporaryFolder()
    defer { try? fm.removeItem(at: base) }
    let storage = storage(base)
    let (project, folder) = try await soundProject(storage, base)
    let timeline = try await EditComposition.make(project, folder, projectFolder: folder)
    let session = EditorSession(project, url: folder, timeline: timeline, registry: SilentRegistry(),
                                storage: storage, projectFolder: folder)
    defer { session.close() }
    session.command(.mute, 1)
    let item = try #require(session.player.currentItem)
    #expect(try await !item.asset.loadTracks(withMediaType: .audio).isEmpty && item.audioMix != nil)
    func status(_ key: String) throws -> Any? {
      (try JSONSerialization.jsonObject(with: Data(session.status().utf8)) as? [String: Any])?[key]
    }
    func position() throws -> Int { try #require(status("position") as? Int) }
    // The picture is longer than the sound, so playback must go on after the last sound.
    session.command(.seek, 3000)
    for _ in 0..<100 where try position() < 2900 { try await Task.sleep(for: .milliseconds(20)) }
    session.command(.playPause, 0)
    for _ in 0..<150 where try position() < 3900 { try await Task.sleep(for: .milliseconds(20)) }
    #expect(try position() >= 3900)
    for _ in 0..<50 where try status("playing") as? Bool == true { try await Task.sleep(for: .milliseconds(20)) }
    #expect(try position() == 4000)
    // Play again starts at the beginning, with sound.
    session.command(.playPause, 0)
    for _ in 0..<100 where session.player.currentTime().seconds < 0.1 { try await Task.sleep(for: .milliseconds(20)) }
    #expect(session.player.rate != 0)
    #expect(try position() < 1500)
    #expect(try status("rendered") as? Bool == true)
    #expect(try status("error") as? String == "")

    // The end is after the last sound. Going there must not start playback.
    session.command(.seek, 4000)
    try await Task.sleep(for: .milliseconds(200))
    #expect(try position() == 4000)
    #expect(try status("playing") as? Bool == false)

    // Muting the only sounds leaves no media to play. The position must not jump.
    session.command(.seek, 1000)
    for _ in 0..<100 where try position() > 1100 { try await Task.sleep(for: .milliseconds(20)) }
    var tracks = project.tracks
    for index in tracks.indices { tracks[index].muted = true }
    let payload = EditPayload(edit: project.edit, assets: nil, clips: nil, tracks: tracks, groups: nil, assetFolders: nil)
    try await session.apply(payload, number: 1)
    #expect(session.player.currentItem == nil)
    #expect(abs(try position() - 1000) < 60)
  }

  /// A silence proposal on a clip project: cut clips, and no ranges.
  @Test @MainActor func previewOfCutClipsSavesNothingAndIsUndone() async throws {
    let base = try temporaryFolder()
    defer { try? fm.removeItem(at: base) }
    let storage = storage(base)
    let (project, folder) = try await soundProject(storage, base)
    let timeline = try await EditComposition.make(project, folder, projectFolder: folder)
    let session = EditorSession(project, url: folder, timeline: timeline, registry: SilentRegistry(),
                                storage: storage, projectFolder: folder)
    defer { session.close() }
    let file = folder.appendingPathComponent("project.json")
    let before = try Data(contentsOf: file)

    // Removes 500 to 1000 ms: the picture and the first sound are split, and the rest moves left.
    var cut: [TimelineClip] = []
    for clip in project.clips {
      for (start, end) in [(Int64(0), Int64(500)), (1000, 4000)] {
        let from = max(start, clip.timelineStartMs), to = min(end, clip.timelineEndMs)
        guard from < to else { continue }
        var part = clip
        part.id = UUID().uuidString
        part.sourceStartMs = clip.sourceStartMs + from - clip.timelineStartMs
        part.sourceEndMs = part.sourceStartMs + to - from
        part.timelineStartMs = start == 0 ? from : from - 500
        part.timelineEndMs = part.timelineStartMs + to - from
        cut.append(part)
      }
    }
    #expect(cut.count == 5)
    var json = try #require(JSONSerialization.jsonObject(with: Data(project.jsonString().utf8)) as? [String: Any])
    let edit = try #require(json["edit"] as? [String: Any])
    #expect((edit["ranges"] as? [Any])?.isEmpty == true)
    json = edit.merging(json.filter { ["assets", "tracks", "groups", "assetFolders"].contains($0.key) }) { a, _ in a }
    json["clips"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(cut))
    let payload = try EditPayload.decode(String(decoding: JSONSerialization.data(withJSONObject: json), as: UTF8.self))

    try await session.preview(payload: payload)
    #expect(session.previewing && session.timeline.duration.seconds == 3.5)
    #expect(session.timeline.audioTracks.flatMap(\.slices).count == 3)
    #expect(session.project.clips == project.clips && session.revision == 0)
    // Editing waits until the preview is closed.
    await #expect(throws: MediaFailure.self) { try await session.apply(payload, number: 1) }
    try await session.flush()
    #expect(try Data(contentsOf: file) == before)

    try await session.preview(payload: nil)
    #expect(!session.previewing && session.timeline.duration.seconds == 4)
    #expect(session.timeline.audioTracks.flatMap(\.slices).count == 2)
    #expect(session.project.clips == project.clips)
    #expect(try Data(contentsOf: file) == before)
    try await session.apply(payload, number: 1)
    #expect(session.project.clips == cut && session.timeline.duration.seconds == 3.5)
  }

  // MARK: - Loudness

  private func tone(_ amplitude: Double, seconds: Double, right: Bool = true) -> [Float] {
    (0..<Int(seconds * 48000)).flatMap { i -> [Float] in
      let value = Float(amplitude * sin(2 * .pi * 997 * Double(i) / 48000))
      return [value, right ? value : 0]
    }
  }

  @Test func meterFollowsTheStandard() throws {
    // A 997 Hz sine at full scale in one channel is -3.01 LUFS. A second channel adds 3.01 dB.
    let one = loudness(tone(1, seconds: 3, right: false))
    #expect(abs(try #require(one.integrated) + 3.01) < 0.05)
    let both = loudness(tone(pow(10, -23.0 / 20), seconds: 3))
    #expect(abs(try #require(both.integrated) + 23) < 0.05)
    #expect(abs(20 * log10(Double(both.peak)) + 23) < 0.05)

    #expect(loudness([Float](repeating: 0, count: 480_000)).integrated == nil)
    #expect(loudness([]).integrated == nil)
    #expect(loudness(tone(1, seconds: 0.3)).integrated == nil)
    // Long pauses are gated out and must not lower the result.
    let paused = loudness(tone(0.1, seconds: 3) + tone(0.0005, seconds: 6))
    #expect(abs(try #require(paused.integrated) + 20) < 0.3)
  }

  @Test func levelerReachesTheTargetAndHoldsPeaks() throws {
    // Quiet speech level with one loud click.
    var samples = tone(0.02, seconds: 4)
    for i in 96_000 * 2..<96_002 * 2 { samples[i] = i % 4 < 2 ? 0.8 : -0.8 }
    var leveler = LoudnessLeveler()
    samples.withUnsafeBufferPointer { leveler.measure($0, at: 0) }
    let prepared = leveler.prepare(target: -16)
    #expect(prepared)
    // In uneven pieces, as a reader delivers them.
    var start = 0
    for size in [1000, 7001, 48_000, 1_000_000] {
      let end = min(samples.count / 2, start + size)
      samples[(start * 2)..<(end * 2)].withUnsafeMutableBufferPointer { leveler.apply($0, at: start) }
      start = end
    }
    #expect(start == samples.count / 2)
    #expect(samples.allSatisfy { abs($0) <= LoudnessLeveler.ceiling })
    #expect(abs(try #require(leveler.result.integrated) + 16) < 1)
    // Away from the click the gain is constant.
    let quiet = try level(samples, from: 0.5, to: 1), later = try level(samples, from: 3, to: 3.5)
    #expect(abs(quiet / later - 1) < 0.001 && abs(quiet / (0.02 / 2.0.squareRoot()) - Double(leveler.gain)) < 0.01)

    var silent = LoudnessLeveler()
    [Float](repeating: 0, count: 96_000).withUnsafeBufferPointer { silent.measure($0, at: 0) }
    let silentPrepared = silent.prepare(target: -14)
    #expect(!silentPrepared)
  }

  @Test func exportReachesTheTargetLoudness() async throws {
    let base = try temporaryFolder()
    defer { try? fm.removeItem(at: base) }
    let storage = storage(base)
    let (project, folder) = try await soundProject(storage, base, amplitude: 0.01)
    let timeline = try await EditComposition.make(project, folder, projectFolder: folder)

    let plain = base.appendingPathComponent("plain.mp4")
    try await MovieExport().write(timeline, edit: project.edit, options: settings, to: plain)
    let before = try #require(loudness(try await samples(plain)).integrated)
    #expect(before < -38)

    var options = settings
    options.targetLufs = -16
    let job = MovieExport()
    let first = try await job.write(timeline, edit: project.edit, options: options, to: plain, keepExisting: true)
    #expect(first.lastPathComponent == "plain 2.mp4" && job.progress == 1)
    let after = try #require(loudness(try await samples(first)).integrated)
    #expect(abs(after + 16) < 1)
    let measured = try #require(job.loudness)
    #expect(abs(measured.result - after) < 0.5 && abs(measured.source - before) < 0.5)
    let info = try await FrameSampler.metadata(first, loudness: measured)
    #expect(info.contains("loudnessLufs"))
    // The first export was not replaced.
    #expect(abs(try #require(loudness(try await samples(plain)).integrated) - before) < 0.01)

    for target in [-31.0, -7, .nan] {
      options.targetLufs = target
      await #expect(throws: MediaFailure.self) {
        try await MovieExport().write(timeline, edit: project.edit, options: options, to: plain)
      }
    }
  }

  /// Uploads make their movies one after the other, and one that waits can leave at once.
  @Test @MainActor func uploadMoviesTakeTurns() async throws {
    let base = try temporaryFolder()
    defer { try? fm.removeItem(at: base) }
    let (project, folder) = try await soundProject(storage(base), base, amplitude: 0.01)
    let timeline = try await EditComposition.make(project, folder, projectFolder: folder)
    let movies = (0..<3).map { _ in UploadMovie(project.id, timeline, project.edit) }
    let files = (0..<3).map { base.appendingPathComponent("upload \($0).mp4") }
    let options = settings
    let first = Task { try await movies[0].write(to: files[0], options: options) }
    while movies[0].waiting || !UploadMovie.isBeingMade(project.id) { await Task.yield() }
    let second = Task { try await movies[1].write(to: files[1], options: options, indexFirst: true) }
    let third = Task { try await movies[2].write(to: files[2], options: options) }
    while !movies[1].waiting || !movies[2].waiting { await Task.yield() }
    second.cancel()
    await #expect(throws: CancellationError.self) { try await second.value }
    try await first.value
    try await third.value
    #expect(files.map { fm.fileExists(atPath: $0.path) } == [true, false, true])
    #expect(!UploadMovie.isBeingMade(project.id) && movies[2].progress == 1)
  }

  @Test func textsForEachPlatformStayWithTheProject() async throws {
    let base = try temporaryFolder()
    defer { try? fm.removeItem(at: base) }
    let storage = storage(base)
    let id = try await storage.createEmptyProject(name: "Video").0.id
    let texts = try PublishTexts(json: #"{"youTube":{"title":"A","tags":["b"]},"instagram":{"caption":""}}"#)
    try await storage.setPublishTexts(id, texts)
    _ = try await storage.updateProjectMetadata(id, name: "New", description: nil, tags: nil)
    let saved = try await storage.load(id).0
    #expect(saved.publishTexts == texts && saved.name == "New")
    #expect(saved.publishTexts?.youTube?.description == nil && saved.publishTexts?.instagram?.caption == "")
    let json = try saved.jsonString()
    #expect(json.contains(#""publishTexts""#))
    // Damaged texts are left out; the project still opens.
    var fields = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    fields["publishTexts"] = ["youTube": 1]
    let damaged = try JSONDecoder().decode(MovieProject.self, from: JSONSerialization.data(withJSONObject: fields))
    #expect(damaged.publishTexts == nil && damaged.name == "New")
    try await storage.setPublishTexts(id, nil)
    #expect(try await storage.load(id).0.publishTexts == nil)
    #expect(throws: MediaFailure.self) { try PublishTexts(json: "[]") }
    #expect(throws: MediaFailure.self) {
      try PublishTexts(json: #"{"instagram":{"caption":"\#(String(repeating: "a", count: 65536))"}}"#)
    }
  }

  /// The other export path: a real video track, with its own sound mixed with an audio asset.
  @Test func videoExportReachesTheTargetLoudness() async throws {
    let base = try temporaryFolder()
    defer { try? fm.removeItem(at: base) }
    let storage = storage(base)
    let (source, sourceFolder) = try await soundProject(storage, base, amplitude: 0.02)
    let movie = base.appendingPathComponent("movie.mp4")
    try await MovieExport().write(
      try await EditComposition.make(source, sourceFolder, projectFolder: sourceFolder),
      edit: source.edit, options: settings, to: movie)

    let (created, folder) = try await storage.createEmptyProject(name: "Video")
    let video = try await storage.importAsset(created.id, from: movie)
    let sound = try await storage.importAsset(created.id, from: base.appendingPathComponent("first.wav"))
    var project = try await storage.load(created.id).0
    let picture = TimelineTrack(id: UUID().uuidString, kind: "video", name: "Picture")
    let voice = TimelineTrack(id: UUID().uuidString, kind: "audio", name: "Voice")
    project.tracks = [picture, voice]
    project.clips = [
      TimelineClip(id: UUID().uuidString, assetId: video.id, trackId: picture.id, sourceRole: "video",
                   sourceStartMs: 0, sourceEndMs: 3500, timelineStartMs: 0, timelineEndMs: 3500,
                   muted: false, volume: 1, fitMode: "fit", placeholder: false),
      audioClip(sound, voice, at: 1600, for: 1800),
    ]
    let timeline = try await EditComposition.make(project, folder, projectFolder: folder)
    #expect(!timeline.hasNoVideoTracks)
    var options = settings
    options.targetLufs = -14
    let url = base.appendingPathComponent("loud.mp4")
    let job = MovieExport()
    try await job.write(timeline, edit: project.edit, options: options, to: url)
    #expect(job.progress == 1)
    #expect(abs(try #require(loudness(try await samples(url)).integrated) + 14) < 1)
  }

  @Test @MainActor func voiceAssetsAreNamedAfterTheirFirstWords() {
    #expect(ProjectBridge.voiceLabel("Hello there") == "Hello there")
    #expect(ProjectBridge.voiceLabel("one two three\nfour five six seven") == "one two three four five six…")
    #expect(ProjectBridge.voiceLabel(String(repeating: "a", count: 200)).count == 60)
  }

  @Test func anImageAssetBecomesTheThumbnailUnchanged() async throws {
    let base = try temporaryFolder()
    defer { try? fm.removeItem(at: base) }
    let storage = storage(base)
    let id = try await storage.createEmptyProject(name: "Cover").0.id
    let context = try #require(CGContext(data: nil, width: 1080, height: 1920, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let picture = base.appendingPathComponent("cover.png")
    let png = try #require(NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:]))
    try png.write(to: picture)
    let image = try await storage.importAsset(id, from: picture, origin: "ai_generated")
    _ = try await storage.saveProjectThumbnail(id, fromAsset: image.id)
    let saved = try #require(try await storage.projectThumbnailURL(id))
    #expect(try Data(contentsOf: saved) == png)

    let tone = base.appendingPathComponent("tone.wav")
    try writeTone(tone, seconds: 0.2)
    let sound = try await storage.importAsset(id, from: tone)
    for wrong in [sound.id, UUID().uuidString] {
      await #expect(throws: MediaFailure.self) { try await storage.saveProjectThumbnail(id, fromAsset: wrong) }
    }
    #expect(try Data(contentsOf: saved) == png)
  }
}
