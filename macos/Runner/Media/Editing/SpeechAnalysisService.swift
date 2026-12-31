import AVFoundation
import Speech
import os

struct SpeechWordToken: Equatable, Sendable {
  let text: String
  let startMs: Int64
  let endMs: Int64
  /// Nil when the recognizer does not report it.
  let confidence: Double?
}

/// A part of a recording that is recognized on its own. Times are relative to the span.
struct SpeechChunk: Equatable, Sendable {
  let startMs: Int64
  let endMs: Int64
  /// How much of the start was already in the previous chunk. Zero after a cut in a pause.
  let overlapMs: Int64
}

/// SFSpeechRecognizer starts its transcription again after a pause, so the last result is not
/// always the whole text. This keeps every utterance.
struct SpeechResultCollector {
  private var finished: [SpeechWordToken] = []
  private var open: [SpeechWordToken] = []

  /// `complete` is true for a final result, or one with speechRecognitionMetadata: its times are set.
  mutating func add(_ tokens: [SpeechWordToken], complete: Bool) {
    guard let first = tokens.first else { return }
    if let last = open.last, last.endMs > 0, first.startMs >= last.endMs { keep(open) }
    if complete {
      keep(tokens)
      open = []
    } else {
      open = tokens
    }
  }

  var tokens: [SpeechWordToken] {
    guard let first = open.first, let last = open.last, last.endMs > 0,
          first.startMs >= (finished.last?.endMs ?? 0) else { return finished }
    return finished + open
  }

  // Never drops an utterance: only the same words again replace what is there.
  private mutating func keep(_ tokens: [SpeechWordToken]) {
    guard let first = tokens.first else { return }
    let end = finished.last?.endMs ?? 0
    let covered = finished.filter { $0.startMs >= first.startMs }
    let words = Set(tokens.map { $0.text.lowercased() })
    if covered.filter({ words.contains($0.text.lowercased()) }).count * 2 >= covered.count {
      finished.removeAll { $0.startMs >= first.startMs }
      finished += tokens
    } else if first.startMs + 1000 >= end {
      finished += tokens
    } else {
      // Other words at an earlier time: the clock started again too.
      finished += tokens.map {
        SpeechWordToken(text: $0.text, startMs: $0.startMs + end, endMs: $0.endMs + end, confidence: $0.confidence)
      }
    }
  }
}

/// What recognizes a language on this Mac. The transcribers need macOS 26.
enum SpeechEngine: Equatable, Sendable {
  case recognizer
  case transcriber(String)
  case dictation(String)
}

struct SpeechLanguages: Equatable, Sendable {
  var recognizer: [String] = []
  var transcriber: [String] = []
  var dictation: [String] = []

  var all: [String] {
    Set((recognizer + transcriber + dictation).map { $0.replacingOccurrences(of: "_", with: "-") }).sorted()
  }
}

struct StoredSpeechSegment: Codable, Equatable {
  let start: Int64
  let end: Int64
  let text: String
  let confidence: Double?
  let energyPeak: Double?

  init(_ segment: SpeechSegment) {
    start = segment.start
    end = segment.end
    text = segment.text
    confidence = segment.confidence
    energyPeak = segment.energyPeak
  }

  var speechSegment: SpeechSegment {
    SpeechSegment(
      start: start,
      end: end,
      text: text,
      confidence: confidence,
      energyPeak: energyPeak
    )
  }
}

struct SpeechCacheRecord: Codable, Equatable {
  let key: String
  let locale: String
  let segments: [StoredSpeechSegment]
}

@MainActor
final class SpeechAnalysisService {
  private nonisolated static let pauseBreakMs: Int64 = 450
  private nonisolated static let maxSegmentMs: Int64 = 12_000
  private nonisolated static let energyBucketMs: Int64 = 50
  private nonisolated static let sampleRate: Double = 16_000
  private nonisolated static let permissionReason =
    "Allow Speech Recognition access in System Settings > Privacy & Security."

  /// SFSpeechRecognizer is made for about a minute of audio.
  private nonisolated static let minChunkMs: Int64 = 45_000
  private nonisolated static let maxChunkMs: Int64 = 55_000
  private nonisolated static let chunkOverlapMs: Int64 = 2_000
  private nonisolated static let languages = OSAllocatedUnfairLock<SpeechLanguages?>(initialState: nil)

  private var job: Task<SpeechResult, Error>?
  private var operation = ""
  private let progress = OSAllocatedUnfairLock(initialState: 0.0)

  init() {
    // The macOS 26 lists are async; `availability` needs them at once.
    Task.detached(priority: .utility) { _ = await Self.loadLanguages() }
  }

  func fraction(_ id: String) -> Double {
    id == operation ? progress.withLock { $0 } : 0
  }

  func cancel(_ id: String? = nil) {
    if id == nil || id == operation {
      job?.cancel()
    }
  }

  /// Reads the language lists again, then answers.
  func currentAvailability(locale: String? = nil) async -> String {
    _ = await Self.loadLanguages()
    return availability(locale: locale)
  }

  func availability(locale: String? = nil) -> String {
    let resolved = Self.resolveLocale(locale)
    let known = Self.languages.withLock { $0 }
    let engine = Self.chooseEngine(
      resolved,
      onDevice: SFSpeechRecognizer(locale: resolved)?.supportsOnDeviceRecognition ?? false,
      languages: known ?? SpeechLanguages()
    )
    let status = SFSpeechRecognizer.authorizationStatus()

    let reason: String?
    if engine == nil {
      reason = known.map { Self.unavailableReason(resolved.identifier, $0) }
        ?? "The list of speech languages is still loading. Ask again in a moment."
    } else if status == .denied || status == .restricted {
      reason = Self.permissionReason
    } else {
      reason = nil
    }

    let dict: [String: Any] = [
      "available": reason == nil,
      "supportsOnDevice": engine != nil,
      "authorizationStatus": Self.authorizationName(status),
      "locale": resolved.identifier,
      "reason": reason ?? NSNull(),
      "supportedLocales": known?.all ?? [],
    ]
    guard let data = try? JSONSerialization.data(withJSONObject: dict) else { return "{\"available\":false}" }
    return String(decoding: data, as: UTF8.self)
  }

  /// With `assetId` the sound of exactly that asset, otherwise of the first audible clip.
  nonisolated static func resolvePrimaryAudioSource(
    project: MovieProject,
    fallbackURL: URL,
    folder: URL?,
    assetId: String? = nil
  ) throws -> (url: URL, trackID: Int32?)? {
    if assetId == nil,
       let legacyTrackID = project.trackIDs["audio"],
       !project.media.isEmpty,
       FileManager.default.isReadableFile(atPath: fallbackURL.path) {
      return (fallbackURL, legacyTrackID)
    }
    let root = folder ?? (project.media.isEmpty
      ? fallbackURL
      : fallbackURL.deletingLastPathComponent().deletingLastPathComponent())
    let resolvedRootPath = root.appendingPathComponent("Media").resolvingSymlinksInPath().path
    func safeMediaURL(_ relative: String) -> URL? {
      guard SchemaV2.isValidRelativeMediaPath(relative) else { return nil }
      let fileURL = root.appendingPathComponent(relative)
      guard let values = try? fileURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey]),
            values.isSymbolicLink != true,
            values.isRegularFile == true,
            fileURL.resolvingSymlinksInPath().path.hasPrefix(resolvedRootPath + "/"),
            FileManager.default.isReadableFile(atPath: fileURL.path) else { return nil }
      return fileURL
    }
    let assetById = Dictionary(
      uniqueKeysWithValues: project.assets.map { ($0.id.lowercased(), $0) }
    )
    if let assetId {
      guard let asset = assetById[assetId.lowercased()] else {
        throw MediaFailure("There is no asset \(assetId) in this project.")
      }
      let audioInfo = asset.tracks["audio"]
      // Without any track metadata only the file itself can tell.
      let silent = audioInfo == nil && asset.channels <= 0 && !asset.tracks.isEmpty
      guard !["image", "ai_placeholder", "script"].contains(asset.kind), !silent else {
        throw MediaFailure("\"\(asset.label)\" has no sound.")
      }
      guard let relative = asset.relativeMediaPath, let fileURL = safeMediaURL(relative) else {
        throw MediaFailure("The file of \"\(asset.label)\" is missing or cannot be read.")
      }
      return (fileURL, audioInfo?.trackID)
    }
    let orderedClips = TrackRules.audibleClips(project.tracks, project.clips)
      .sorted { $0.timelineStartMs < $1.timelineStartMs }
    for clip in orderedClips {
      guard let asset = assetById[clip.assetId.lowercased()],
            asset.kind != "image",
            asset.kind != "ai_placeholder",
            let relative = asset.relativeMediaPath else { continue }
      let audioInfo = asset.tracks["audio"]
      if audioInfo == nil && asset.channels <= 0 { continue }
      if let fileURL = safeMediaURL(relative) {
        return (fileURL, audioInfo?.trackID)
      }
    }
    // Fallback: if an audio-bearing clip's asset metadata omitted tracks["audio"]/channels,
    // still try readable video/audio files so AVAsset can inspect the actual tracks.
    for clip in orderedClips {
      guard let asset = assetById[clip.assetId.lowercased()],
            asset.kind != "image",
            asset.kind != "ai_placeholder",
            let relative = asset.relativeMediaPath else { continue }
      if let fileURL = safeMediaURL(relative) {
        return (fileURL, asset.tracks["audio"]?.trackID)
      }
    }
    return nil
  }

  func analyze(_ request: SpeechRequest, _ project: MovieProject, _ url: URL, folder: URL? = nil) async throws -> SpeechResult {
    guard job == nil else {
      throw MediaFailure("Speech analysis is already running.")
    }
    guard request.projectId == project.id else {
      throw MediaFailure("Project identity mismatch for speech analysis.")
    }
    guard let resolvedAudio = try Self.resolvePrimaryAudioSource(
      project: project,
      fallbackURL: url,
      folder: folder,
      assetId: request.assetId
    ) else {
      throw MediaFailure("No readable audio track found on the project timeline.")
    }
    let sourceURL = resolvedAudio.url
    let trackID = resolvedAudio.trackID

    let locale = Self.resolveLocale(request.locale)
    let localeID = locale.identifier
    operation = request.operation
    progress.withLock { $0 = 0 }
    let meter = progress
    let spans = request.spans
    let assetId = request.assetId

    let task = Task.detached(priority: .utility) { () throws -> SpeechResult in
      let languages = await Self.loadLanguages()
      let onDevice = SFSpeechRecognizer(locale: locale)?.supportsOnDeviceRecognition ?? false
      func unavailable(_ reason: String) -> SpeechResult {
        SpeechResult(available: false, locale: localeID, segments: [], reason: reason)
      }
      guard let engine = Self.chooseEngine(locale, onDevice: onDevice, languages: languages) else {
        return unavailable(Self.unavailableReason(localeID, languages))
      }
      var status = SFSpeechRecognizer.authorizationStatus()
      // The macOS 26 transcribers need no permission, but a refusal counts for them too.
      if status == .notDetermined, engine == .recognizer {
        status = await Self.requestAuthorization()
      }
      guard status == .authorized || (status == .notDetermined && engine != .recognizer) else {
        return unavailable(Self.permissionReason)
      }
      return try await Self.run(
        url: sourceURL,
        trackID: trackID,
        assetId: assetId,
        spans: spans,
        engine: engine,
        locale: locale,
        localeID: localeID,
        progress: meter
      )
    }
    job = task
    defer { job = nil }

    let result = try await task.value
    if task.isCancelled { throw CancellationError() }
    progress.withLock { $0 = 1 }
    return result
  }

  // MARK: - Pure nonisolated helpers (unit-testable without permissions)

  nonisolated static func resolveLocale(_ identifier: String?) -> Locale {
    if let identifier = identifier?.trimmingCharacters(in: .whitespacesAndNewlines),
       !identifier.isEmpty {
      return Locale(identifier: identifier)
    }
    return Locale.current
  }

  nonisolated static func unavailableReason(_ localeID: String, _ languages: SpeechLanguages) -> String {
    let all = languages.all
    return "On-device speech recognition is unavailable for \(localeID). "
      + (all.isEmpty ? "This Mac has no speech languages." : "Languages that work on this Mac: \(all.joined(separator: ", ")).")
  }

  nonisolated static func chooseEngine(
    _ locale: Locale,
    onDevice: Bool,
    languages: SpeechLanguages
  ) -> SpeechEngine? {
    if onDevice { return .recognizer }
    if let match = matchLocale(locale, in: languages.transcriber) { return .transcriber(match) }
    if let match = matchLocale(locale, in: languages.dictation) { return .dictation(match) }
    return nil
  }

  /// "hi" and "hi-IN" both find "hi_IN". The systems' own `supportedLocale(equivalentTo:)`
  /// also returns languages that it does not support.
  nonisolated static func matchLocale(_ locale: Locale, in identifiers: [String]) -> String? {
    func parts(_ language: Locale.Language) -> (String?, String?) {
      (language.languageCode?.identifier, language.region?.identifier)
    }
    let wanted = parts(locale.language)
    let usual = parts(Locale.Language(identifier: locale.language.maximalIdentifier))
    for target in [wanted, usual] {
      if let match = identifiers.first(where: { parts(Locale(identifier: $0).language) == target }) {
        return match
      }
    }
    return nil
  }

  private nonisolated static func loadLanguages() async -> SpeechLanguages {
    var result = SpeechLanguages()
    result.recognizer = SFSpeechRecognizer.supportedLocales()
      .filter { SFSpeechRecognizer(locale: $0)?.supportsOnDeviceRecognition ?? false }
      .map(\.identifier)
    if #available(macOS 26, *) {
      if SpeechTranscriber.isAvailable {
        result.transcriber = await SpeechTranscriber.supportedLocales.map(\.identifier)
      }
      result.dictation = await DictationTranscriber.supportedLocales.map(\.identifier)
    }
    let found = result
    languages.withLock { $0 = found }
    return found
  }

  nonisolated static func authorizationName(_ status: SFSpeechRecognizerAuthorizationStatus) -> String {
    switch status {
    case .notDetermined: return "notDetermined"
    case .denied: return "denied"
    case .restricted: return "restricted"
    case .authorized: return "authorized"
    @unknown default: return "unknown"
    }
  }

  nonisolated static func cacheDirectory(for mediaURL: URL) -> URL {
    let parent = mediaURL.deletingLastPathComponent()
    // Imported assets are one level deeper, in Media/Assets.
    for media in [parent, parent.deletingLastPathComponent()] where media.lastPathComponent == "Media" {
      return media.deletingLastPathComponent().appendingPathComponent("Cache")
    }
    return parent.appendingPathComponent("Cache")
  }

  nonisolated static func cacheKey(
    path: String,
    trackID: Int32,
    inode: UInt64,
    size: UInt64,
    modified: TimeInterval,
    locale: String,
    spans: [AudioSpan],
    assetId: String? = nil
  ) -> String {
    let spanList = spans.map { "\($0.start)-\($0.end)" }.joined(separator: ",")
    return "\(path)|\(trackID)|\(inode)|\(size)|\(modified)|\(locale)|\(spanList)|\(assetId?.lowercased() ?? "first")|v2"
  }

  /// Cuts a long span in the middle of its longest pause between `minMs` and `maxMs`. Without a
  /// pause it cuts at `maxMs`, and the next chunk repeats the last `overlapMs`.
  nonisolated static func planChunks(
    envelope: [Double],
    bucketMs: Int64 = energyBucketMs,
    minMs: Int64 = minChunkMs,
    maxMs: Int64 = maxChunkMs,
    overlapMs: Int64 = chunkOverlapMs
  ) -> [SpeechChunk] {
    let total = Int64(envelope.count) * bucketMs
    var chunks: [SpeechChunk] = []
    var start: Int64 = 0
    var overlap: Int64 = 0
    while total - start > maxMs {
      let window = Int((start + minMs) / bucketMs)..<Int((start + maxMs) / bucketMs)
      if let cut = quietCenter(envelope, window) {
        let end = Int64(cut) * bucketMs
        chunks.append(SpeechChunk(startMs: start, endMs: end, overlapMs: overlap))
        start = end
        overlap = 0
      } else {
        let end = start + maxMs
        chunks.append(SpeechChunk(startMs: start, endMs: end, overlapMs: overlap))
        start = end - overlapMs
        overlap = overlapMs
      }
    }
    if total > start { chunks.append(SpeechChunk(startMs: start, endMs: total, overlapMs: overlap)) }
    return chunks
  }

  /// The middle bucket of the longest quiet run of at least 200 ms.
  private nonisolated static func quietCenter(_ envelope: [Double], _ window: Range<Int>) -> Int? {
    let sorted = envelope[window].sorted()
    guard !sorted.isEmpty else { return nil }
    let floor = sorted[sorted.count / 10], loud = sorted[sorted.count * 9 / 10]
    let limit = max(0.01, min(floor * 2, loud * 0.25))
    var best: Range<Int>?
    var first: Int?
    for i in window.lowerBound...window.upperBound {
      if i < window.upperBound, envelope[i] <= limit {
        if first == nil { first = i }
      } else if let a = first {
        if i - a > (best?.count ?? 3) { best = a..<i }
        first = nil
      }
    }
    return best.map { ($0.lowerBound + $0.upperBound) / 2 }
  }

  /// Joins two chunks that share `overlap`: both keep their side of a word that both heard.
  nonisolated static func mergeTokens(
    _ previous: [SpeechWordToken],
    _ next: [SpeechWordToken],
    overlap: Range<Int64>
  ) -> [SpeechWordToken] {
    guard !overlap.isEmpty else { return previous + next }
    func middle(_ token: SpeechWordToken) -> Int64 { (token.startMs + token.endMs) / 2 }
    func word(_ token: SpeechWordToken) -> String {
      token.text.lowercased().filter { $0.isLetter || $0.isNumber }
    }
    let center = (overlap.lowerBound + overlap.upperBound) / 2
    var match: (left: Int, right: Int, distance: Int64)?
    for (i, a) in previous.enumerated() where a.endMs > overlap.lowerBound {
      for (j, b) in next.enumerated() where b.startMs < overlap.upperBound {
        let shift = abs(middle(a) - middle(b))
        guard shift <= 400, !word(a).isEmpty, word(a) == word(b) else { continue }
        // The shift counts more, so that "very very" is not paired crosswise.
        let distance = abs(middle(a) - center) + 4 * shift
        if distance < (match?.distance ?? .max) { match = (i, j, distance) }
      }
    }
    if let match { return Array(previous[...match.left] + next[(match.right + 1)...]) }
    return previous.filter { middle($0) < center } + next.filter { middle($0) >= center }
  }

  /// Apple's on-device Hindi model (seen on macOS 26.4) counts time at half speed from the start of
  /// each result, and gives no confidence: nil from the transcriber, 0 from SFSpeechRecognizer.
  /// Times that already use the whole result are left alone.
  nonisolated static func correctHindiTimes(
    _ runs: [SpeechWordToken], locale: String, startMs: Int64, endMs: Int64
  ) -> [SpeechWordToken] {
    func corrected(_ ms: Int64) -> Int64 { startMs + (ms - startMs) * 2 }
    guard Locale(identifier: locale).language.languageCode == .hindi,
          runs.allSatisfy({ ($0.confidence ?? 0) == 0 }),
          let last = runs.map(\.endMs).max(), corrected(last) <= endMs + 500 else { return runs }
    return runs.map {
      SpeechWordToken(text: $0.text, startMs: min(endMs, corrected($0.startMs)),
                      endMs: min(endMs, corrected($0.endMs)), confidence: nil)
    }
  }

  /// Makes words from the transcribers' text runs, which can hold several words or part of one.
  nonisolated static func wordTokens(_ runs: [SpeechWordToken]) -> [SpeechWordToken] {
    var words: [SpeechWordToken] = []
    var joined = false
    for run in runs {
      let length = max(1, run.text.count)
      func time(_ offset: Int) -> Int64 {
        run.startMs + (run.endMs - run.startMs) * Int64(offset) / Int64(length)
      }
      var offset = 0
      for part in run.text.split(omittingEmptySubsequences: false, whereSeparator: \.isWhitespace) {
        let end = offset + part.count
        if !part.isEmpty {
          // Languages without spaces would become one endless word.
          if joined, let last = words.last, time(end) - last.startMs <= 2_000 {
            words[words.count - 1] = SpeechWordToken(
              text: last.text + part, startMs: last.startMs, endMs: max(last.endMs, time(end)),
              confidence: last.confidence ?? run.confidence)
          } else {
            words.append(SpeechWordToken(
              text: String(part), startMs: time(offset), endMs: time(end), confidence: run.confidence))
          }
        }
        joined = end < run.text.count ? false : !part.isEmpty
        offset = end + 1
      }
    }
    return words
  }

  nonisolated static func groupSegments(
    _ tokens: [SpeechWordToken],
    offsetMs: Int64,
    envelope: [Double],
    bucketMs: Int64 = energyBucketMs,
    pauseMs: Int64 = pauseBreakMs,
    maxDurationMs: Int64 = maxSegmentMs
  ) -> [SpeechSegment] {
    var groups: [SpeechSegment] = []
    var words: [String] = []
    var groupStart: Int64 = 0
    var groupEnd: Int64 = 0
    var confidenceSum = 0.0
    var confidenceCount = 0

    func peakEnergy(startRelMs: Int64, endRelMs: Int64) -> Double? {
      guard !envelope.isEmpty, bucketMs > 0 else { return nil }
      let first = max(0, min(envelope.count - 1, Int(max(0, startRelMs) / bucketMs)))
      let last = max(first, min(envelope.count - 1, Int(max(0, endRelMs) / bucketMs)))
      guard let maxPeak = envelope[first...last].max() else { return nil }
      return min(1.0, max(0.0, maxPeak))
    }

    func flush() {
      guard !words.isEmpty else { return }
      let text = words.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
      words.removeAll(keepingCapacity: true)
      defer {
        confidenceSum = 0
        confidenceCount = 0
      }
      guard !text.isEmpty else { return }
      let start = offsetMs + groupStart
      let end = max(start, offsetMs + groupEnd)
      let confidence = confidenceCount > 0
        ? min(1.0, max(0.0, confidenceSum / Double(confidenceCount)))
        : nil
      let energyPeak = peakEnergy(startRelMs: groupStart, endRelMs: groupEnd)
      groups.append(
        SpeechSegment(
          start: start,
          end: end,
          text: text,
          confidence: confidence,
          energyPeak: energyPeak
        )
      )
    }

    for token in tokens {
      let cleaned = token.text.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !cleaned.isEmpty else { continue }
      let tokenStart = max(0, token.startMs)
      let tokenEnd = max(tokenStart, token.endMs)

      if !words.isEmpty {
        let gap = tokenStart - groupEnd
        let projected = max(groupEnd, tokenEnd) - groupStart
        let endedSentence = words.last.map(endsSentence) ?? false
        if gap >= pauseMs || endedSentence || projected > maxDurationMs {
          flush()
        }
      }

      if words.isEmpty {
        groupStart = tokenStart
        groupEnd = tokenEnd
      } else {
        groupEnd = max(groupEnd, tokenEnd)
      }
      words.append(cleaned)
      if let confidence = token.confidence {
        confidenceSum += min(1.0, max(0.0, confidence))
        confidenceCount += 1
      }
    }

    flush()
    return groups
  }

  private nonisolated static func endsSentence(_ word: String) -> Bool {
    let closers = CharacterSet(charactersIn: "\"'”’)]")
    var scalars = word.unicodeScalars
    while let last = scalars.last, closers.contains(last) {
      scalars.removeLast()
    }
    guard let terminal = scalars.last else { return false }
    return ".?!।。？！".unicodeScalars.contains(terminal)
  }

  // MARK: - Execution pipeline

  private nonisolated static func requestAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
    await withCheckedContinuation { continuation in
      SFSpeechRecognizer.requestAuthorization { status in
        continuation.resume(returning: status)
      }
    }
  }

  private nonisolated static func run(
    url: URL,
    trackID: Int32?,
    assetId: String?,
    spans: [AudioSpan],
    engine: SpeechEngine,
    locale: Locale,
    localeID: String,
    progress: OSAllocatedUnfairLock<Double>
  ) async throws -> SpeechResult {
    try Task.checkCancellation()
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
    let inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
    let size = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
    let asset = AVURLAsset(url: url)
    let audioTracks = try await asset.loadTracks(withMediaType: .audio)
    let resolvedTrack = (trackID.flatMap { id in audioTracks.first(where: { $0.trackID == id }) }) ?? audioTracks.first
    guard let track = resolvedTrack else {
      throw MediaFailure("No readable audio track found in \(url.lastPathComponent).")
    }
    let key = cacheKey(
      path: url.path,
      trackID: track.trackID,
      inode: inode,
      size: size,
      modified: modified,
      locale: localeID,
      spans: spans,
      assetId: assetId
    )

    let cacheDir = cacheDirectory(for: url)
    let cacheURL = cacheDir.appendingPathComponent(
      assetId.map { "transcript-\($0.lowercased()).json" } ?? "transcript.json")
    if let cached = try? Data(contentsOf: cacheURL),
       let record = try? JSONDecoder().decode(SpeechCacheRecord.self, from: cached),
       record.key == key,
       record.locale == localeID {
      progress.withLock { $0 = 1 }
      return SpeechResult(
        available: true,
        locale: localeID,
        segments: record.segments.map(\.speechSegment),
        reason: nil
      )
    }

    if spans.isEmpty {
      progress.withLock { $0 = 1 }
      return SpeechResult(available: true, locale: localeID, segments: [], reason: nil)
    }

    let available = try await track.load(.timeRange)
    if #available(macOS 26, *) { try await installModel(for: engine) }

    try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)

    let total = Double(spans.reduce(Int64(0)) { $0 + max(0, $1.end - $1.start) })
    var done = 0.0
    var allSegments: [SpeechSegment] = []

    for span in spans {
      try Task.checkCancellation()
      let spanDuration = Double(max(0, span.end - span.start))
      defer {
        done += spanDuration
        let fraction = total > 0 ? min(1, max(0, done / total)) : 1
        progress.withLock { $0 = fraction }
      }

      guard span.end > span.start else { continue }
      let requestedRange = CMTimeRange(
        start: CMTime(value: span.start, timescale: 1000),
        end: CMTime(value: span.end, timescale: 1000)
      )
      let intersection = CMTimeRangeGetIntersection(available, otherRange: requestedRange)
      guard intersection.isValid, !intersection.isEmpty else { continue }

      let tempURL = cacheDir.appendingPathComponent("speech-\(UUID().uuidString).caf")
      defer { try? FileManager.default.removeItem(at: tempURL) }

      let extracted = try await exportSpan(
        asset: asset,
        track: track,
        range: intersection,
        to: tempURL
      )
      guard !extracted.envelope.isEmpty else { continue }

      let before = done
      let tokens = try await recognizeChunks(
        planChunks(envelope: extracted.envelope),
        of: tempURL,
        offsetMs: extracted.offsetMs,
        engine: engine,
        locale: locale
      ) { fraction in
        guard total > 0 else { return }
        // Reading the audio is the first tenth.
        let value = min(1, (before + spanDuration * (0.1 + 0.9 * fraction)) / total)
        progress.withLock { $0 = value }
      }
      let grouped = groupSegments(
        tokens,
        offsetMs: extracted.offsetMs,
        envelope: extracted.envelope
      )
      allSegments.append(contentsOf: grouped)
    }

    try Task.checkCancellation()
    let record = SpeechCacheRecord(
      key: key,
      locale: localeID,
      segments: allSegments.map(StoredSpeechSegment.init)
    )
    if let data = try? JSONEncoder().encode(record) {
      try? data.write(to: cacheURL, options: .atomic)
    }

    progress.withLock { $0 = 1 }
    return SpeechResult(
      available: true,
      locale: localeID,
      segments: allSegments,
      reason: nil
    )
  }

  /// Returns the words with times relative to the span.
  private nonisolated static func recognizeChunks(
    _ chunks: [SpeechChunk],
    of url: URL,
    offsetMs: Int64,
    engine: SpeechEngine,
    locale: Locale,
    progress: (Double) -> Void
  ) async throws -> [SpeechWordToken] {
    var tokens: [SpeechWordToken] = []
    for (index, chunk) in chunks.enumerated() {
      progress(Double(index) / Double(chunks.count))
      let part = url.deletingLastPathComponent().appendingPathComponent("speech-\(UUID().uuidString).caf")
      defer { try? FileManager.default.removeItem(at: part) }
      try copyChunk(chunk, of: url, to: part)

      var words: [SpeechWordToken]?
      var failure: Error?
      for _ in 0..<2 where words == nil {
        try Task.checkCancellation()
        do {
          words = try await withTimeLimit(.milliseconds(60_000 + 4 * (chunk.endMs - chunk.startMs)),
                                          "Recognition took too long.") {
            try await recognize(url: part, engine: engine, locale: locale)
          }
        } catch is CancellationError {
          throw CancellationError()
        } catch {
          failure = error
        }
      }
      guard let words else {
        let from = clock(offsetMs + chunk.startMs), to = clock(offsetMs + chunk.endMs)
        throw MediaFailure("Speech recognition failed between \(from) and \(to) of the source: "
          + (failure?.localizedDescription ?? "unknown error"))
      }
      let placed = words.map {
        SpeechWordToken(text: $0.text, startMs: $0.startMs + chunk.startMs,
                        endMs: $0.endMs + chunk.startMs, confidence: $0.confidence)
      }
      tokens = mergeTokens(tokens, placed, overlap: chunk.startMs..<(chunk.startMs + chunk.overlapMs))
    }
    return tokens
  }

  nonisolated static func clock(_ ms: Int64) -> String {
    String(format: "%d:%02d", ms / 60_000, ms / 1000 % 60)
  }

  private nonisolated static func copyChunk(_ chunk: SpeechChunk, of url: URL, to output: URL) throws {
    let source = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
    let format = source.processingFormat
    let target = try AVAudioFile(forWriting: output, settings: source.fileFormat.settings,
                                 commonFormat: .pcmFormatInt16, interleaved: true)
    func frame(_ ms: Int64) -> AVAudioFramePosition {
      min(source.length, AVAudioFramePosition(Double(ms) * format.sampleRate / 1000))
    }
    source.framePosition = frame(chunk.startMs)
    let end = frame(chunk.endMs)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65_536) else {
      throw MediaFailure("Cannot prepare temporary transcription audio file.")
    }
    while source.framePosition < end {
      try Task.checkCancellation()
      try source.read(into: buffer, frameCount: AVAudioFrameCount(min(65_536, end - source.framePosition)))
      guard buffer.frameLength > 0 else { break }
      try target.write(from: buffer)
    }
  }

  /// Returns when `work` ends, the caller is cancelled or the time is up, even if `work` ignores
  /// cancellation.
  nonisolated static func withTimeLimit<T: Sendable>(
    _ limit: Duration,
    _ message: String,
    _ work: @escaping @Sendable () async throws -> T
  ) async throws -> T {
    let (results, output) = AsyncThrowingStream<T, Error>.makeStream()
    let worker = Task {
      do {
        output.yield(try await work())
        output.finish()
      } catch {
        output.finish(throwing: error)
      }
    }
    let timer = Task {
      try await Task.sleep(for: limit)
      output.finish(throwing: MediaFailure(message))
    }
    defer {
      worker.cancel()
      timer.cancel()
    }
    for try await result in results { return result }
    throw CancellationError()
  }

  private struct ExtractedSpan {
    let offsetMs: Int64
    let envelope: [Double]
  }

  private nonisolated static func exportSpan(
    asset: AVURLAsset,
    track: AVAssetTrack,
    range: CMTimeRange,
    to outputURL: URL
  ) async throws -> ExtractedSpan {
    let pcmSettings: [String: Any] = [
      AVFormatIDKey: kAudioFormatLinearPCM,
      AVSampleRateKey: sampleRate,
      AVNumberOfChannelsKey: 1,
      AVLinearPCMBitDepthKey: 16,
      AVLinearPCMIsFloatKey: false,
      AVLinearPCMIsBigEndianKey: false,
      AVLinearPCMIsNonInterleaved: false,
    ]

    let reader = try AVAssetReader(asset: asset)
    reader.timeRange = range
    let readerOutput = AVAssetReaderTrackOutput(track: track, outputSettings: pcmSettings)
    guard reader.canAdd(readerOutput) else {
      throw MediaFailure("Cannot decode microphone track for transcription.")
    }
    reader.add(readerOutput)

    let writer = try AVAssetWriter(outputURL: outputURL, fileType: .caf)
    let writerInput = AVAssetWriterInput(mediaType: .audio, outputSettings: pcmSettings)
    writerInput.expectsMediaDataInRealTime = false
    guard writer.canAdd(writerInput) else {
      throw MediaFailure("Cannot prepare temporary transcription audio file.")
    }
    writer.add(writerInput)

    guard reader.startReading() else {
      throw MediaFailure("Cannot read microphone samples for transcription.")
    }
    defer {
      if reader.status == .reading {
        reader.cancelReading()
      }
    }
    guard writer.startWriting() else {
      throw MediaFailure(writer.error?.localizedDescription ?? "Cannot start transcription audio writer.")
    }

    var sessionStarted = false
    var offsetMs = Int64((range.start.seconds * 1000).rounded())
    let framesPerBucket = max(1, Int((sampleRate * Double(energyBucketMs) / 1000.0).rounded()))
    var envelope: [Double] = []
    var bucketPeak = 0.0
    var bucketFrames = 0

    while let sample = readerOutput.copyNextSampleBuffer() {
      try Task.checkCancellation()
      if !sessionStarted {
        let pts = sample.presentationTimeStamp
        if pts.isNumeric, pts.seconds.isFinite {
          offsetMs = Int64((pts.seconds * 1000).rounded())
          writer.startSession(atSourceTime: pts)
        } else {
          writer.startSession(atSourceTime: range.start)
        }
        sessionStarted = true
      }

      if let block = sample.dataBuffer, sample.numSamples > 0 {
        let byteCount = sample.numSamples * MemoryLayout<Int16>.size
        var pcm = [Int16](repeating: 0, count: sample.numSamples)
        let copyStatus = pcm.withUnsafeMutableBytes { raw in
          CMBlockBufferCopyDataBytes(
            block,
            atOffset: 0,
            dataLength: min(byteCount, CMBlockBufferGetDataLength(block)),
            destination: raw.baseAddress!
          )
        }
        if copyStatus == noErr {
          for value in pcm {
            let amp = min(1.0, abs(Double(value)) / 32768.0)
            if amp > bucketPeak { bucketPeak = amp }
            bucketFrames += 1
            if bucketFrames >= framesPerBucket {
              envelope.append(bucketPeak)
              bucketPeak = 0.0
              bucketFrames = 0
            }
          }
        }
      }

      while !writerInput.isReadyForMoreMediaData {
        try Task.checkCancellation()
        if writer.status == .failed || writer.status == .cancelled {
          throw MediaFailure(writer.error?.localizedDescription ?? "Temporary audio write failed.")
        }
        try await Task.sleep(for: .milliseconds(2))
      }

      if !writerInput.append(sample) {
        writer.cancelWriting()
        throw MediaFailure(writer.error?.localizedDescription ?? "Failed appending transcription audio.")
      }
    }

    if bucketFrames > 0 {
      envelope.append(bucketPeak)
    }

    if !sessionStarted {
      writer.cancelWriting()
      return ExtractedSpan(offsetMs: offsetMs, envelope: [])
    }

    writerInput.markAsFinished()
    await writer.finishWriting()

    if Task.isCancelled {
      throw CancellationError()
    }
    guard reader.status == .completed else {
      throw MediaFailure(reader.error?.localizedDescription ?? "Microphone decode interrupted.")
    }
    guard writer.status == .completed else {
      throw MediaFailure(writer.error?.localizedDescription ?? "Temporary audio export failed.")
    }

    return ExtractedSpan(offsetMs: offsetMs, envelope: envelope)
  }

  private final class RecognitionState: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: State())
    private struct State {
      var task: SFSpeechRecognitionTask?
      var resumed = false
      var cancelled = false
    }

    func setTask(_ task: SFSpeechRecognitionTask) {
      let shouldCancel = lock.withLock { state -> Bool in
        state.task = task
        return state.cancelled
      }
      if shouldCancel {
        task.cancel()
      }
    }

    func cancel() {
      let task = lock.withLock { state -> SFSpeechRecognitionTask? in
        state.cancelled = true
        return state.task
      }
      task?.cancel()
    }

    func beginResume() -> Bool {
      lock.withLock { state in
        guard !state.resumed else { return false }
        state.resumed = true
        return true
      }
    }

    var isCancelled: Bool {
      lock.withLock { $0.cancelled }
    }
  }

  private nonisolated static func recognize(
    url: URL,
    engine: SpeechEngine,
    locale: Locale
  ) async throws -> [SpeechWordToken] {
    if engine == .recognizer {
      let file = try AVAudioFile(forReading: url)
      let lengthMs = Int64((Double(file.length) / file.processingFormat.sampleRate * 1000).rounded())
      let words = try await recognize(url: url, locale: locale)
      return correctHindiTimes(words, locale: locale.identifier, startMs: 0, endMs: lengthMs)
    }
    guard #available(macOS 26, *) else { throw MediaFailure("This language needs macOS 26.") }
    return try await transcribe(url: url, engine: engine)
  }

  // MARK: - macOS 26 transcribers

  /// The languages SFSpeechRecognizer cannot do on this Mac, such as Hindi. Audio stays here;
  /// macOS may download Apple's language model once.
  @available(macOS 26, *)
  private nonisolated static func installModel(for engine: SpeechEngine) async throws {
    let module: any SpeechModule
    let locale: String
    switch engine {
    case .recognizer: return
    case .transcriber(let id): (module, locale) = (transcriber(id), id)
    case .dictation(let id): (module, locale) = (dictation(id), id)
    }
    if await AssetInventory.status(forModules: [module]) == .installed { return }
    do {
      try await withTimeLimit(.seconds(600), "The download took more than 10 minutes.") {
        // An app may reserve only a few languages at a time.
        let reserved = await AssetInventory.reservedLocales
        if reserved.count >= AssetInventory.maximumReservedLocales,
           !reserved.contains(where: { $0.identifier == locale }), let old = reserved.first {
          await AssetInventory.release(reservedLocale: old)
        }
        let request = try await AssetInventory.assetInstallationRequest(supporting: [module])
        // The request alone is enough when the model is already on this Mac.
        if await AssetInventory.status(forModules: [module]) == .installed { return }
        try await request?.downloadAndInstall()
      }
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      throw MediaFailure("macOS could not install Apple's speech model for \(locale): "
        + "\(error.localizedDescription) Connect to the internet and try again. Your audio stays on this Mac.")
    }
  }

  @available(macOS 26, *)
  private nonisolated static func transcriber(_ locale: String) -> SpeechTranscriber {
    SpeechTranscriber(locale: Locale(identifier: locale), transcriptionOptions: [], reportingOptions: [],
                      attributeOptions: [.audioTimeRange, .transcriptionConfidence])
  }

  @available(macOS 26, *)
  private nonisolated static func dictation(_ locale: String) -> DictationTranscriber {
    DictationTranscriber(locale: Locale(identifier: locale), contentHints: [], transcriptionOptions: [.punctuation],
                         reportingOptions: [], attributeOptions: [.audioTimeRange, .transcriptionConfidence])
  }

  @available(macOS 26, *)
  private nonisolated static func transcribe(url: URL, engine: SpeechEngine) async throws -> [SpeechWordToken] {
    switch engine {
    case .recognizer: return []
    case .transcriber(let id):
      let module = transcriber(id)
      return try await transcribe(url: url, module: module, results: module.results) { wordTokens(timedRuns($0.text)) }
    case .dictation(let id):
      let module = dictation(id)
      return try await transcribe(url: url, module: module, results: module.results) { result in
        wordTokens(correctHindiTimes(
          timedRuns(result.text), locale: id,
          startMs: Int64((result.range.start.seconds * 1000).rounded()),
          endMs: Int64((result.range.end.seconds * 1000).rounded())))
      }
    }
  }

  @available(macOS 26, *)
  private nonisolated static func transcribe<Results: AsyncSequence & Sendable>(
    url: URL,
    module: any SpeechModule,
    results: Results,
    words: @escaping @Sendable (Results.Element) -> [SpeechWordToken]
  ) async throws -> [SpeechWordToken] {
    let analyzer = SpeechAnalyzer(modules: [module])
    let reader = Task {
      var tokens: [SpeechWordToken] = []
      for try await result in results { tokens += words(result) }
      return tokens
    }
    return try await withTaskCancellationHandler {
      do {
        if let end = try await analyzer.analyzeSequence(from: AVAudioFile(forReading: url)) {
          try await analyzer.finalizeAndFinish(through: end)
        } else {
          await analyzer.cancelAndFinishNow()
        }
        let tokens = try await reader.value
        try Task.checkCancellation()
        return tokens
      } catch {
        reader.cancel()
        await analyzer.cancelAndFinishNow()
        if Task.isCancelled { throw CancellationError() }
        throw error
      }
    } onCancel: {
      reader.cancel()
      Task { await analyzer.cancelAndFinishNow() }
    }
  }

  @available(macOS 26, *)
  private nonisolated static func timedRuns(_ text: AttributedString) -> [SpeechWordToken] {
    var last: Int64 = 0
    return text.runs.map { run in
      let range = run.audioTimeRange
      let start = range.map { Int64(($0.start.seconds * 1000).rounded()) } ?? last
      last = max(start, range.map { Int64(($0.end.seconds * 1000).rounded()) } ?? start)
      return SpeechWordToken(text: String(text[run.range].characters), startMs: start, endMs: last,
                             confidence: run.transcriptionConfidence)
    }
  }

  // MARK: - SFSpeechRecognizer

  private nonisolated static func recognize(url: URL, locale: Locale) async throws -> [SpeechWordToken] {
    try Task.checkCancellation()
    guard let recognizer = SFSpeechRecognizer(locale: locale),
          recognizer.supportsOnDeviceRecognition else {
      throw MediaFailure("The on-device speech model for \(locale.identifier) is not available.")
    }

    let request = SFSpeechURLRecognitionRequest(url: url)
    request.requiresOnDeviceRecognition = true
    // Partial results show where the transcription starts again after a pause.
    request.shouldReportPartialResults = true

    let collector = OSAllocatedUnfairLock(initialState: SpeechResultCollector())
    let state = RecognitionState()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let task = recognizer.recognitionTask(with: request) { result, error in
          if let error {
            let nsError = error as NSError
            let isCancelled = state.isCancelled
              || (nsError.domain == "kAFAssistantErrorDomain" && (nsError.code == 216 || nsError.code == 301))
              || nsError.code == NSUserCancelledError
            if isCancelled {
              if state.beginResume() {
                continuation.resume(throwing: CancellationError())
              }
              return
            }
            // No speech, or none after the last pause, is not a failure.
            if nsError.domain == "kAFAssistantErrorDomain" && nsError.code == 1110 {
              if state.beginResume() {
                continuation.resume(returning: collector.withLock { $0.tokens })
              }
              return
            }
            if state.beginResume() {
              continuation.resume(throwing: error)
            }
            return
          }

          guard let result else { return }
          let tokens = result.bestTranscription.segments.map { segment -> SpeechWordToken in
            let startMs = Int64((segment.timestamp * 1000).rounded())
            let endMs = Int64(((segment.timestamp + segment.duration) * 1000).rounded())
            return SpeechWordToken(
              text: segment.substring,
              startMs: startMs,
              endMs: max(startMs, endMs),
              confidence: Double(segment.confidence)
            )
          }
          let complete = result.isFinal || result.speechRecognitionMetadata != nil
          collector.withLock { $0.add(tokens, complete: complete) }
          if result.isFinal, state.beginResume() {
            continuation.resume(returning: collector.withLock { $0.tokens })
          }
        }
        state.setTask(task)
      }
    } onCancel: {
      state.cancel()
    }
  }
}
