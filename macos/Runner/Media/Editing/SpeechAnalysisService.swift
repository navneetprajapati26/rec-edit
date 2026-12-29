import AVFoundation
import Speech
import os

struct SpeechWordToken: Equatable, Sendable {
  let text: String
  let startMs: Int64
  let endMs: Int64
  let confidence: Double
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
  private nonisolated static let unavailableReason =
    "On-device speech recognition is unavailable for this locale."
  private nonisolated static let permissionReason =
    "Allow Speech Recognition access in System Settings > Privacy & Security."

  private var job: Task<SpeechResult, Error>?
  private var operation = ""
  private let progress = OSAllocatedUnfairLock(initialState: 0.0)

  func fraction(_ id: String) -> Double {
    id == operation ? progress.withLock { $0 } : 0
  }

  func cancel(_ id: String? = nil) {
    if id == nil || id == operation {
      job?.cancel()
    }
  }

  func availability(locale: String? = nil) -> String {
    let resolved = Self.resolveLocale(locale)
    let localeID = resolved.identifier
    let recognizer = SFSpeechRecognizer(locale: resolved)
    let supportsOnDevice = recognizer?.supportsOnDeviceRecognition ?? false
    let status = SFSpeechRecognizer.authorizationStatus()
    let statusName = Self.authorizationName(status)

    let available: Bool
    let reason: String?
    if recognizer == nil || !supportsOnDevice {
      available = false
      reason = Self.unavailableReason
    } else if status == .denied || status == .restricted {
      available = false
      reason = Self.permissionReason
    } else {
      available = true
      reason = nil
    }

    let dict: [String: Any] = [
      "available": available,
      "supportsOnDevice": supportsOnDevice,
      "authorizationStatus": statusName,
      "locale": localeID,
      "reason": reason ?? NSNull(),
    ]
    if let data = try? JSONSerialization.data(withJSONObject: dict) {
      return String(decoding: data, as: UTF8.self)
    }
    return "{\"available\":false,\"supportsOnDevice\":false,\"authorizationStatus\":\"\(statusName)\",\"locale\":\"\(localeID)\",\"reason\":\"\(Self.unavailableReason)\"}"
  }

  nonisolated static func resolvePrimaryAudioSource(
    project: MovieProject,
    fallbackURL: URL,
    folder: URL?
  ) -> (url: URL, trackID: Int32?)? {
    if let legacyTrackID = project.trackIDs["audio"],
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
    guard let resolvedAudio = Self.resolvePrimaryAudioSource(
      project: project,
      fallbackURL: url,
      folder: folder
    ) else {
      throw MediaFailure("No readable audio track found on the project timeline.")
    }
    let sourceURL = resolvedAudio.url
    let trackID = resolvedAudio.trackID

    let locale = Self.resolveLocale(request.locale)
    let localeID = locale.identifier
    guard let recognizer = SFSpeechRecognizer(locale: locale),
          recognizer.supportsOnDeviceRecognition else {
      return SpeechResult(
        available: false,
        locale: localeID,
        segments: [],
        reason: Self.unavailableReason
      )
    }

    var authStatus = SFSpeechRecognizer.authorizationStatus()
    if authStatus == .notDetermined {
      authStatus = await Self.requestAuthorization()
    }
    guard authStatus == .authorized else {
      return SpeechResult(
        available: false,
        locale: localeID,
        segments: [],
        reason: Self.permissionReason
      )
    }

    operation = request.operation
    progress.withLock { $0 = 0 }
    let meter = progress
    let spans = request.spans

    let task = Task.detached(priority: .utility) { () throws -> SpeechResult in
      try await Self.run(
        url: sourceURL,
        trackID: trackID,
        spans: spans,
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
    let projectFolder = parent.lastPathComponent == "Media"
      ? parent.deletingLastPathComponent()
      : parent
    return projectFolder.appendingPathComponent("Cache")
  }

  nonisolated static func cacheKey(
    path: String,
    trackID: Int32,
    inode: UInt64,
    size: UInt64,
    modified: TimeInterval,
    locale: String,
    spans: [AudioSpan]
  ) -> String {
    let spanList = spans.map { "\($0.start)-\($0.end)" }.joined(separator: ",")
    return "\(path)|\(trackID)|\(inode)|\(size)|\(modified)|\(locale)|\(spanList)|v1"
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
      let clampedConfidence = min(1.0, max(0.0, token.confidence))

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
      confidenceSum += clampedConfidence
      confidenceCount += 1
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
    return terminal == "." || terminal == "?" || terminal == "!"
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
    spans: [AudioSpan],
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
      spans: spans
    )

    let cacheDir = cacheDirectory(for: url)
    let cacheURL = cacheDir.appendingPathComponent("transcript.json")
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

      if total > 0 {
        let mid = min(1, max(0, (done + spanDuration * 0.4) / total))
        progress.withLock { $0 = mid }
      }

      try Task.checkCancellation()
      let tokens = try await recognize(url: tempURL, locale: locale)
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

  private nonisolated static func recognize(url: URL, locale: Locale) async throws -> [SpeechWordToken] {
    try Task.checkCancellation()
    guard let recognizer = SFSpeechRecognizer(locale: locale),
          recognizer.supportsOnDeviceRecognition else {
      throw MediaFailure(unavailableReason)
    }

    let request = SFSpeechURLRecognitionRequest(url: url)
    request.requiresOnDeviceRecognition = true
    request.shouldReportPartialResults = false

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
            // No speech detected in this span is not a fatal failure.
            if nsError.domain == "kAFAssistantErrorDomain" && nsError.code == 1110 {
              if state.beginResume() {
                continuation.resume(returning: [])
              }
              return
            }
            if state.beginResume() {
              continuation.resume(throwing: MediaFailure("Speech recognition failed: \(error.localizedDescription)"))
            }
            return
          }

          guard let result, result.isFinal else { return }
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
          if state.beginResume() {
            continuation.resume(returning: tokens)
          }
        }
        state.setTask(task)
      }
    } onCancel: {
      state.cancel()
    }
  }
}
