import AVFoundation
import os

/// Turns text into an audio file with the voices installed on this Mac. Nothing is sent anywhere.
@MainActor
final class VoiceService {
  private nonisolated static let installHint =
    "Install one in System Settings > Accessibility > Spoken Content > System Voice."

  private var busy = false

  /// The installed voices without novelty and personal voices, best quality first in a language.
  static func voices() -> [VoiceInfo] {
    sorted(AVSpeechSynthesisVoice.speechVoices()
      .filter { $0.voiceTraits.isDisjoint(with: [.isNoveltyVoice, .isPersonalVoice]) }
      .map { VoiceInfo(id: $0.identifier, name: $0.name, language: $0.language, quality: qualityName($0.quality)) })
  }

  /// Writes the spoken text to `url`: AAC, or plain PCM when the extension is caf.
  func synthesize(_ request: VoiceRequest, to url: URL) async throws {
    let text = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty, text.count <= 5000 else {
      throw MediaFailure("The text for a voice must have 1 to 5000 characters.")
    }
    let speed = request.rate ?? 1, pitch = request.pitch ?? 1
    guard (0.5...2).contains(speed) else { throw MediaFailure("The voice rate must be between 0.5 and 2.") }
    guard (0.5...2).contains(pitch) else { throw MediaFailure("The voice pitch must be between 0.5 and 2.") }
    guard !busy else {
      throw MediaFailure("Another voice is being created. Try again when it is finished.")
    }
    let info = try Self.chooseVoice(id: request.voiceId, language: request.language, in: Self.voices()) {
      AVSpeechSynthesisVoice(language: $0)?.identifier
    }
    guard let voice = AVSpeechSynthesisVoice(identifier: info.id) else {
      throw MediaFailure("The voice \(info.name) cannot be loaded. \(Self.installHint)")
    }
    busy = true
    defer { busy = false }

    // Both are only used on the main actor.
    nonisolated(unsafe) let utterance = AVSpeechUtterance(string: text)
    utterance.voice = voice
    utterance.rate = Self.utteranceRate(speed)
    utterance.pitchMultiplier = Float(pitch)
    nonisolated(unsafe) let synthesizer = AVSpeechSynthesizer()
    let writer = VoiceFileWriter(url)
    do {
      let limit = Duration.seconds(60 + text.count / 25)
      try await SpeechAnalysisService.withTimeLimit(limit, "The voice took too long to create.") {
        try await withCheckedThrowingContinuation { continuation in
          writer.finished = { continuation.resume(with: $0) }
          Task { @MainActor in
            synthesizer.write(utterance) { writer.add($0) }
          }
        }
      }
      try Task.checkCancellation()
    } catch {
      synthesizer.stopSpeaking(at: .immediate)
      writer.cancel()
      try? FileManager.default.removeItem(at: url)
      throw error
    }
  }

  // MARK: - Pure helpers

  nonisolated static func qualityName(_ quality: AVSpeechSynthesisVoiceQuality) -> String {
    switch quality {
    case .premium: return "premium"
    case .enhanced: return "enhanced"
    default: return "standard"
    }
  }

  nonisolated static func sorted(_ voices: [VoiceInfo]) -> [VoiceInfo] {
    voices.sorted { a, b in
      if a.language != b.language { return a.language < b.language }
      if a.quality != b.quality { return rank(a) > rank(b) }
      return a.name.localizedStandardCompare(b.name) == .orderedAscending
    }
  }

  private nonisolated static func rank(_ voice: VoiceInfo) -> Int {
    ["standard", "enhanced", "premium"].firstIndex(of: voice.quality) ?? 0
  }

  /// An id must match exactly. A language takes its best voice: "hi" also finds hi-IN.
  nonisolated static func chooseVoice(
    id: String?,
    language: String?,
    in voices: [VoiceInfo],
    systemDefault: (String) -> String? = { _ in nil }
  ) throws -> VoiceInfo {
    if let id, !id.isEmpty {
      guard let voice = voices.first(where: { $0.id == id }) else {
        throw MediaFailure("There is no voice with the id \(id) on this Mac. List the voices to see what is installed.")
      }
      return voice
    }
    let asked = language?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let wanted = Locale.Language(identifier: asked.isEmpty ? Locale.current.identifier : asked)
    func code(_ voice: VoiceInfo) -> Locale.Language { Locale.Language(identifier: voice.language) }

    var found = voices.filter { code($0).languageCode == wanted.languageCode }
    if let region = wanted.region {
      let exact = found.filter { code($0).region == region }
      if !exact.isEmpty { found = exact }
    }
    if found.isEmpty, asked.isEmpty {
      found = voices.filter { code($0).languageCode == .english }
    }
    guard let top = found.map(rank).max() else {
      throw MediaFailure("No voice for \(asked.isEmpty ? "your language" : asked) is installed. \(installHint)")
    }
    let best = sorted(found.filter { rank($0) == top })
    // The system's own choice is usually the most natural of equal voices.
    let preferred = systemDefault(asked.isEmpty ? best[0].language : asked.replacingOccurrences(of: "_", with: "-"))
    return best.first { $0.id == preferred } ?? best[0]
  }

  /// The system's rate is not linear: 0 is half speed, 0.5 normal and 1 four times as fast.
  /// Points measured with the durations of the same text at different rates.
  nonisolated static func utteranceRate(_ speed: Double) -> Float {
    let points = [(0.5, 0.0), (0.59, 0.1), (0.71, 0.2), (0.91, 0.4), (1.0, 0.5),
                  (1.29, 0.55), (1.59, 0.6), (1.83, 0.65), (2.1, 0.7)]
    guard let upper = points.firstIndex(where: { $0.0 >= speed }), upper > 0 else { return 0 }
    let (a, b) = (points[upper - 1], points[upper])
    return Float(a.1 + (b.1 - a.1) * (speed - a.0) / (b.0 - a.0))
  }
}

/// Encodes the synthesizer's buffers off the main thread. An empty buffer ends the speech.
private final class VoiceFileWriter: @unchecked Sendable {
  private let url: URL
  private let queue = DispatchQueue(label: "recedit.voice", qos: .userInitiated)
  // Only used on `queue`, except that `finished` is set before the first buffer.
  private var file: AVAudioFile?
  private var frames: AVAudioFramePosition = 0
  private var ended = false
  var finished: ((Result<Void, Error>) -> Void)?

  init(_ url: URL) { self.url = url }

  func add(_ buffer: AVAudioBuffer) {
    queue.async { [self] in
      guard !ended else { return }
      guard let pcm = buffer as? AVAudioPCMBuffer else {
        return end(.failure(MediaFailure("The voice returned audio that cannot be saved.")))
      }
      guard pcm.frameLength > 0 else {
        return end(frames > 0 ? .success(())
          : .failure(MediaFailure("The voice made no sound for this text. Choose a voice for the language of the text.")))
      }
      do {
        let target = try file ?? open(pcm.format)
        file = target
        try target.write(from: pcm)
        frames += AVAudioFramePosition(pcm.frameLength)
      } catch {
        end(.failure(MediaFailure("The voice could not be saved: \(error.localizedDescription)")))
      }
    }
  }

  /// Returns when the file is closed.
  func cancel() {
    queue.sync { [self] in end(.failure(CancellationError())) }
  }

  // Releasing the file closes it, so it is complete before the caller goes on.
  private func end(_ result: Result<Void, Error>) {
    guard !ended else { return }
    ended = true
    file = nil
    finished?(result)
    finished = nil
  }

  private func open(_ format: AVAudioFormat) throws -> AVAudioFile {
    let settings: [String: Any] = url.pathExtension.lowercased() == "caf" ? format.settings : [
      AVFormatIDKey: kAudioFormatMPEG4AAC,
      AVSampleRateKey: format.sampleRate,
      AVNumberOfChannelsKey: format.channelCount,
      AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
    ]
    return try AVAudioFile(forWriting: url, settings: settings, commonFormat: format.commonFormat,
                           interleaved: format.isInterleaved)
  }
}
