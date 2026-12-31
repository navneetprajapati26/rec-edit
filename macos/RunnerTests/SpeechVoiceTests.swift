import AVFoundation
import Speech
import Testing
@testable import RECedit

struct SpeechVoiceTests {
  private typealias Speech = SpeechAnalysisService

  private func token(_ text: String, _ start: Int64, _ end: Int64, _ confidence: Double? = 1) -> SpeechWordToken {
    SpeechWordToken(text: text, startMs: start, endMs: end, confidence: confidence)
  }

  private func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("speech-voice-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder.appendingPathComponent("Media/Assets"),
                                            withIntermediateDirectories: true)
    return folder
  }

  /// Pigeon sends "\(error)" to Flutter, so it must be the text the user can read.
  @Test func failuresDescribeThemselves() {
    #expect("\(MediaFailure("No voice has this id."))" == "No voice has this id.")
  }

  @Test func hindiTimesAreCorrected() {
    let runs = [token("सब", 61_000, 62_000, nil), token("कीजिए", 67_410, 75_030, nil)]
    func times(_ runs: [SpeechWordToken], _ locale: String = "hi_IN", end: Int64 = 89_954) -> [Int64] {
      Speech.correctHindiTimes(runs, locale: locale, startMs: 60_060, endMs: end).flatMap { [$0.startMs, $0.endMs] }
    }
    #expect(times(runs) == [61_940, 63_940, 74_760, 89_954])
    let given: [Int64] = [61_000, 62_000, 67_410, 75_030]
    #expect(times(runs, "en_US") == given)
    #expect(times(runs, end: 76_000) == given) // The times already fill the result.
    #expect(times([token("सब", 61_000, 62_000, 0.9)]) == [61_000, 62_000])
    // SFSpeechRecognizer reports 0 for these words, and a locale with a hyphen.
    #expect(times([token("सब", 61_000, 62_000, 0)], "hi-IN") == [61_940, 63_940])
  }

  // MARK: - Long transcriptions

  @Test func chunksCutInTheLongestPause() {
    // 130 s of speech with a short pause at 47 s and a longer one at 50 s.
    var envelope = [Double](repeating: 0.4, count: 2600)
    for i in 940..<945 { envelope[i] = 0.001 }
    for i in 1000..<1020 { envelope[i] = 0.001 }
    let chunks = Speech.planChunks(envelope: envelope)
    #expect(chunks.first == SpeechChunk(startMs: 0, endMs: 50_500, overlapMs: 0))
    #expect(chunks[1].startMs == 50_500 && chunks[1].overlapMs == 0)
    #expect(chunks.last?.endMs == 130_000)
    #expect(chunks.allSatisfy { $0.endMs - $0.startMs <= 55_000 })

    #expect(Speech.planChunks(envelope: Array(repeating: 0.4, count: 1000))
      == [SpeechChunk(startMs: 0, endMs: 50_000, overlapMs: 0)])
    #expect(Speech.planChunks(envelope: []).isEmpty)
  }

  @Test func chunksFindPausesAboveBackgroundNoise() {
    var envelope = [Double](repeating: 0.4, count: 1400)
    for i in 1000..<1040 { envelope[i] = 0.05 }
    #expect(Speech.planChunks(envelope: envelope).first?.endMs == 51_000)
  }

  @Test func chunksWithoutAPauseOverlap() {
    let chunks = Speech.planChunks(envelope: Array(repeating: 0.4, count: 2600))
    #expect(chunks == [
      SpeechChunk(startMs: 0, endMs: 55_000, overlapMs: 0),
      SpeechChunk(startMs: 53_000, endMs: 108_000, overlapMs: 2_000),
      SpeechChunk(startMs: 106_000, endMs: 130_000, overlapMs: 2_000),
    ])
  }

  @Test func overlapKeepsEachWordOnce() {
    // The first chunk cuts "recorder" short, the second starts inside "the".
    let first = [token("open", 52_500, 52_900), token("the", 53_000, 53_200), token("screen", 53_300, 53_900),
                 token("record", 54_600, 55_000)]
    let second = [token("a", 53_050, 53_200), token("Screen,", 53_320, 53_900), token("recorder", 54_600, 55_200),
                  token("now", 55_300, 55_600)]
    #expect(Speech.mergeTokens(first, second, overlap: 53_000..<55_000).map(\.text)
      == ["open", "the", "screen", "recorder", "now"])
    // Nothing in common: split in the middle of the overlap.
    #expect(Speech.mergeTokens([token("one", 53_100, 53_300), token("two", 54_500, 54_700)],
                               [token("uno", 53_100, 53_300), token("dos", 54_500, 54_700)],
                               overlap: 53_000..<55_000).map(\.text) == ["one", "dos"])
    let repeated = [token("very", 53_600, 53_850), token("very", 53_900, 54_150)]
    #expect(Speech.mergeTokens(repeated, repeated, overlap: 53_000..<55_000).count == 2)
    #expect(Speech.mergeTokens(first, second, overlap: 0..<0).count == 8)
  }

  @Test func everyUtteranceOfATaskIsKept() {
    var results = SpeechResultCollector()
    // Partial results have no times yet.
    results.add([token("first", 0, 0)], complete: false)
    results.add([token("first", 100, 400), token("part", 500, 900)], complete: true)
    results.add([token("second", 0, 0)], complete: false)
    results.add([token("second", 3000, 3400)], complete: true)
    // The last result starts again after the pause and holds only its own words.
    results.add([token("last", 8000, 8300), token("words", 8400, 8800)], complete: true)
    #expect(results.tokens.map(\.text) == ["first", "part", "second", "last", "words"])

    // A result that repeats everything replaces what it repeats.
    results.add([token("First", 100, 400), token("part", 500, 900), token("second", 3000, 3400),
                 token("last", 8000, 8300), token("word", 8400, 8800), token("only", 9000, 9300)], complete: true)
    #expect(results.tokens.map(\.text) == ["First", "part", "second", "last", "word", "only"])

    // Other words with times from zero again: placed after what is there, never instead of it.
    results.add([token("new", 0, 300), token("clock", 400, 700)], complete: true)
    #expect(results.tokens.count == 8 && results.tokens.last?.endMs == 10_000)

    // A restart that was never marked as complete.
    var restarted = SpeechResultCollector()
    restarted.add([token("lost", 100, 400)], complete: false)
    restarted.add([token("kept", 5000, 5400)], complete: false)
    #expect(restarted.tokens.map(\.text) == ["lost", "kept"])
  }

  @Test func transcriberRunsBecomeWords() {
    let words = Speech.wordTokens([
      token("number ", 0, 200, nil), token("1 ", 200, 300, nil), token("1", 300, 400, nil),
      token(" a ", 400, 500, nil), token("screen", 500, 800, nil), token(". This ", 800, 1000, nil),
    ])
    #expect(words.map(\.text) == ["number", "1", "1", "a", "screen.", "This"])
    #expect(words[4].startMs == 500 && words[5].endMs <= 1000)
    // No confidence is not zero confidence, and a danda ends a Hindi sentence.
    let groups = Speech.groupSegments([token("नमस्ते।", 0, 300, nil), token("आज", 350, 500, nil)],
                                      offsetMs: 0, envelope: [])
    #expect(groups.count == 2 && groups[0].confidence == nil)
  }

  @Test func oldTruncatedTranscriptsAreNotUsed() {
    func key(_ asset: String?) -> String {
      Speech.cacheKey(path: "/a/Media/sources.mov", trackID: 3, inode: 10, size: 500, modified: 100,
                      locale: "en_US", spans: [AudioSpan(start: 0, end: 1000)], assetId: asset)
    }
    #expect(key(nil).hasSuffix("|v2"))
    #expect(Speech.cacheDirectory(for: URL(fileURLWithPath: "/tmp/proj/Media/Assets/voice.m4a")).path == "/tmp/proj/Cache")
    #expect(key(nil) != key("A") && key("A") != key("B") && key("A") == key("a"))
  }

  // MARK: - Languages

  @Test func hindiUsesDictation() {
    let languages = SpeechLanguages(recognizer: ["en-US"], transcriber: ["en_GB", "zh_CN", "zh_TW"],
                                    dictation: ["en_GB", "hi_IN"])
    func engine(_ id: String, onDevice: Bool = false) -> SpeechEngine? {
      Speech.chooseEngine(Locale(identifier: id), onDevice: onDevice, languages: languages)
    }
    #expect(engine("en-US", onDevice: true) == .recognizer)
    #expect(engine("en-GB") == .transcriber("en_GB"))
    for id in ["hi", "hi-IN", "hi_IN"] { #expect(engine(id) == .dictation("hi_IN")) }
    #expect(engine("zh-Hant") == .transcriber("zh_TW"))
    #expect(engine("gu-IN") == nil)
    #expect(languages.all == ["en-GB", "en-US", "hi-IN", "zh-CN", "zh-TW"])
    #expect(Speech.unavailableReason("gu-IN", languages).contains("hi-IN"))
  }

  @Test @MainActor func availabilityNamesTheLanguages() async throws {
    let service = SpeechAnalysisService()
    func answer(_ locale: String) async throws -> [String: Any] {
      let json = await service.currentAvailability(locale: locale)
      return try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }
    let unknown = try await answer("tlh")
    #expect(unknown["available"] as? Bool == false)
    #expect((unknown["reason"] as? String)?.contains("tlh") == true)
    if #available(macOS 26, *), await DictationTranscriber.supportedLocales.contains(where: { $0.identifier == "hi_IN" }) {
      let hindi = try await answer("hi-IN")
      #expect(hindi["supportsOnDevice"] as? Bool == true)
      #expect((hindi["supportedLocales"] as? [String])?.contains("hi-IN") == true)
    }
  }

  @Test func timeLimitDoesNotWaitForStuckWork() async throws {
    let started = ContinuousClock.now
    await #expect(throws: MediaFailure.self) {
      try await Speech.withTimeLimit(.milliseconds(50), "Too long.") {
        // Ignores cancellation.
        await withCheckedContinuation { done in
          DispatchQueue.global().asyncAfter(deadline: .now() + 3) { done.resume() }
        }
      }
    }
    #expect(ContinuousClock.now - started < .seconds(2))
    #expect(try await Speech.withTimeLimit(.seconds(5), "Too long.") { 7 } == 7)
  }

  // MARK: - Asset choice

  private func asset(_ label: String, kind: String = "screen_camera", path: String?,
                     tracks: [String: AssetTrackInfo]) -> ProjectAsset {
    ProjectAsset(id: UUID().uuidString, kind: kind, label: label, relativeMediaPath: path, mediaDurationMs: 200_000,
                 width: 0, height: 0, fps: 30, audioRate: 0, channels: 0, tracks: tracks, createdAt: 0, origin: "imported")
  }

  @Test func assetIdSelectsExactlyThatAsset() throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    for name in ["sources.mov", "Assets/voice.m4a"] {
      try Data([1]).write(to: folder.appendingPathComponent("Media/\(name)"))
    }
    let main = asset("Main", path: "Media/sources.mov", tracks: ["audio": AssetTrackInfo(trackID: 3, offsetSec: 0)])
    let voice = asset("Voice", kind: "audio", path: "Media/Assets/voice.m4a",
                      tracks: ["audio": AssetTrackInfo(trackID: 1, offsetSec: 0)])
    let mute = asset("Mute", path: "Media/sources.mov", tracks: ["screen": AssetTrackInfo(trackID: 1, offsetSec: 0)])
    let gone = asset("Gone", path: "Media/Assets/gone.m4a", tracks: [:])
    let outside = asset("Outside", path: "Media/../../secret.m4a", tracks: [:])
    var project = MovieProject(name: "Assets")
    project.assets = [main, voice, mute, gone, outside]
    // Even a project with its own recorded sound uses the requested asset.
    project.trackIDs = ["audio": 3]
    let fallback = folder.appendingPathComponent("Media/sources.mov")
    func resolve(_ id: String?) throws -> (url: URL, trackID: Int32?)? {
      try Speech.resolvePrimaryAudioSource(project: project, fallbackURL: fallback, folder: folder, assetId: id)
    }

    let found = try #require(try resolve(voice.id.lowercased()))
    #expect(found.url.lastPathComponent == "voice.m4a" && found.trackID == 1)
    let first = try #require(try resolve(nil))
    #expect(first.url == fallback && first.trackID == 3)
    for (id, part) in [(UUID().uuidString, "no asset"), (mute.id, "no sound"), (gone.id, "missing"),
                       (outside.id, "missing")] {
      let error = #expect(throws: MediaFailure.self) { try resolve(id) }
      #expect(error?.errorDescription?.contains(part) == true)
    }
  }

  // MARK: - Voices

  private let voiceList = [
    VoiceInfo(id: "sam", name: "Samantha", language: "en-US", quality: "standard"),
    VoiceInfo(id: "fred", name: "Fred", language: "en-US", quality: "standard"),
    VoiceInfo(id: "ava", name: "Ava", language: "en-US", quality: "premium"),
    VoiceInfo(id: "lekha", name: "Lekha", language: "hi-IN", quality: "standard"),
    VoiceInfo(id: "dan", name: "Daniel", language: "en-GB", quality: "enhanced"),
  ]

  @Test func voiceChoice() throws {
    #expect(VoiceService.sorted(voiceList).map(\.id) == ["dan", "ava", "fred", "sam", "lekha"])
    func choose(_ id: String?, _ language: String?, _ voices: [VoiceInfo]) throws -> String {
      try VoiceService.chooseVoice(id: id, language: language, in: voices) { _ in "sam" }.id
    }
    #expect(try choose(nil, "hi", voiceList) == "lekha")
    #expect(try choose(nil, "hi_IN", voiceList) == "lekha")
    #expect(try choose(nil, "en", voiceList) == "ava")
    #expect(try choose(nil, "en-GB", voiceList) == "dan")
    #expect(try choose("fred", "hi", voiceList) == "fred")
    #expect(try choose(nil, "en-US", voiceList.filter { $0.id != "ava" }) == "sam")
    let missing = #expect(throws: MediaFailure.self) { try choose(nil, "gu", voiceList) }
    #expect(missing?.errorDescription?.contains("Spoken Content") == true)
  }

  @Test func voiceRate() {
    #expect(VoiceService.utteranceRate(1) == AVSpeechUtteranceDefaultSpeechRate)
    #expect(VoiceService.utteranceRate(0.5) == 0)
    #expect(abs(VoiceService.utteranceRate(2) - 0.68) < 0.02)
  }

  @Test @MainActor func voicesLeaveOutNovelties() {
    let voices = VoiceService.voices()
    #expect(!voices.contains { ["Zarvox", "Bubbles"].contains($0.name) })
    #expect(voices.allSatisfy { ["standard", "enhanced", "premium"].contains($0.quality) })
  }

  private static let hasEnglish = AVSpeechSynthesisVoice.speechVoices().contains { $0.language.hasPrefix("en") }

  @Test(.enabled(if: hasEnglish)) @MainActor func voiceFiles() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let service = VoiceService()
    func seconds(_ name: String, _ text: String, rate: Double? = nil) async throws -> Double {
      let url = folder.appendingPathComponent(name)
      try await service.synthesize(VoiceRequest(projectId: "p", text: text, language: "en", rate: rate), to: url)
      let movie = AVURLAsset(url: url)
      #expect(try await movie.load(.isPlayable))
      #expect(try await movie.loadTracks(withMediaType: .audio).count == 1)
      return try await movie.load(.duration).seconds
    }
    let sentence = "Welcome to this short tutorial about recording a screen."
    let short = try await seconds("short.m4a", sentence)
    #expect(short > 1.5 && short < 8)
    let long = try await seconds("long.m4a", "\(sentence) \(sentence) \(sentence)")
    #expect(long > short * 2)
    #expect(try await seconds("fast.m4a", sentence, rate: 2) < short * 0.7)
    #expect(try await seconds("plain.caf", sentence) > 1.5)
  }

  @Test @MainActor func voiceErrorsLeaveNoFile() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("voice.m4a")
    let service = VoiceService()
    for request in [
      VoiceRequest(projectId: "p", text: "Hello", voiceId: "com.example.nobody"),
      VoiceRequest(projectId: "p", text: "  "),
      VoiceRequest(projectId: "p", text: String(repeating: "a", count: 5001)),
      VoiceRequest(projectId: "p", text: "Hello", rate: 3),
      VoiceRequest(projectId: "p", text: "Hello", pitch: .nan),
    ] {
      await #expect(throws: MediaFailure.self) { try await service.synthesize(request, to: url) }
    }
    #expect(!FileManager.default.fileExists(atPath: url.path))
  }

  @Test(.enabled(if: hasEnglish)) @MainActor func voiceCanBeCancelledAndRunsOnce() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let service = VoiceService()
    let url = folder.appendingPathComponent("cancelled.m4a")
    let text = String(repeating: "This is a long sentence about recording. ", count: 100)
    let first = Task { try await service.synthesize(VoiceRequest(projectId: "p", text: text, language: "en"), to: url) }
    try await Task.sleep(for: .milliseconds(100))
    let busy = await #expect(throws: MediaFailure.self) {
      try await service.synthesize(VoiceRequest(projectId: "p", text: "Hello", language: "en"),
                                   to: folder.appendingPathComponent("second.m4a"))
    }
    #expect(busy?.errorDescription?.contains("Another voice") == true)
    first.cancel()
    await #expect(throws: CancellationError.self) { try await first.value }
    #expect(!FileManager.default.fileExists(atPath: url.path))
    try await service.synthesize(VoiceRequest(projectId: "p", text: "Hello again", language: "en"), to: url)
    #expect(FileManager.default.fileExists(atPath: url.path))
  }

  // MARK: - Whole pipeline, only where it needs no permission and no download

  /// British English has no on-device SFSpeechRecognizer model by default, so it uses macOS 26.
  @Test(.enabled { await transcriberReady("en_GB") }) @MainActor
  func longTranscriptionWithTranscriber() async throws { try await transcribeLong("en-GB") }

  @Test(.enabled { recognizerReady("en-US") }) @MainActor
  func longTranscriptionWithRecognizer() async throws { try await transcribeLong("en-US") }

  private static func recognizerReady(_ id: String) -> Bool {
    SFSpeechRecognizer.authorizationStatus() == .authorized
      && SFSpeechRecognizer(locale: Locale(identifier: id))?.supportsOnDeviceRecognition == true && hasEnglish
  }

  private static func transcriberReady(_ id: String) async -> Bool {
    guard #available(macOS 26, *), hasEnglish, SpeechTranscriber.isAvailable,
          ![.denied, .restricted].contains(SFSpeechRecognizer.authorizationStatus()),
          SFSpeechRecognizer(locale: Locale(identifier: id))?.supportsOnDeviceRecognition != true else { return false }
    return await SpeechTranscriber.installedLocales.contains { $0.identifier == id }
  }

  @MainActor private func transcribeLong(_ locale: String) async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let names = ["apple", "banana", "orange", "lemon", "cherry", "tomato", "potato", "carrot"]
    let text = (0..<40).map { "Now we talk about the \(names[$0 % 8]) in this long tutorial about recording a screen." }
      .joined(separator: " ")
    let url = folder.appendingPathComponent("Media/Assets/voice.m4a")
    try await VoiceService().synthesize(VoiceRequest(projectId: "p", text: text, language: "en-US"), to: url)
    let duration = Int64(try await AVURLAsset(url: url).load(.duration).seconds * 1000)
    #expect(duration > 120_000)

    let voice = asset("Voice", kind: "audio", path: "Media/Assets/voice.m4a", tracks: [:])
    var project = MovieProject(name: "Long")
    project.assets = [voice]
    let service = SpeechAnalysisService()
    var request = SpeechRequest(operation: "long", projectId: project.id, spans: [AudioSpan(start: 0, end: duration)],
                                locale: locale, assetId: voice.id)
    let result = try await service.analyze(request, project, folder, folder: folder)
    #expect(result.available && result.reason == nil)
    let segments = result.segments
    #expect(try #require(segments.first).start < 3_000)
    #expect(try #require(segments.last).end > duration - 4_000)
    #expect(zip(segments, segments.dropFirst()).allSatisfy { $0.start <= $1.start })
    let words = segments.map(\.text).joined(separator: " ").lowercased()
    print("SPEECH \(locale) \(duration) ms, \(segments.count) segments, \(words.split(separator: " ").count) words of 560")
    #expect(abs(words.components(separatedBy: "tutorial").count - 1 - 40) <= 1)
    #expect(abs(words.split(separator: " ").count - 560) <= 10)

    let cache = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("Cache").path)
    #expect(cache == ["transcript-\(voice.id.lowercased()).json"])

    request.operation = "cancel"
    request.spans = [AudioSpan(start: 0, end: duration - 1000)]
    let pending = Task { try await service.analyze(request, project, folder, folder: folder) }
    while service.fraction("cancel") < 0.1 { try await Task.sleep(for: .milliseconds(5)) }
    service.cancel("cancel")
    await #expect(throws: CancellationError.self) { try await pending.value }
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("Cache").path).count == 1)
  }
}
