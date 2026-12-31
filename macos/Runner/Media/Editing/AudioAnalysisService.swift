import AVFoundation
import Security
import os

// A single pass with a bounded histogram. Only finished runs survive a window.
struct QuietDetector {
  let options: AudioRequest
  var result: [QuietSection] = []
  private var histogram = Array(repeating: 0, count: 121)
  private var count = 0
  private var threshold: Double
  private var start: Int64?
  private var end: Int64 = 0
  private var energy = 0.0

  init(_ options: AudioRequest) {
    self.options = options
    threshold = options.threshold
  }

  static func db(_ meanSquare: Double) -> Double { 10 * log10(max(1e-12, meanSquare)) }

  mutating func window(_ a: Int64, _ b: Int64, _ power: Double) {
    guard b > a else { return }
    let db = Self.db(power)
    if options.adaptive {
      histogram[min(120,max(0,Int(-db)))] += 1
      count += 1
      if count.isMultiple(of: 250) {
        func percentile(_ target: Int) -> Double {
          var n = 0
          for i in histogram.indices {
            n += histogram[i]
            if n >= target { return -Double(i) }
          }
          return -120
        }
        let floor = percentile(count * 9 / 10)
        // Only tighten the user's cutoff when background and speech are distinct.
        if floor > -95, percentile(count / 10) - floor > 18 {
          threshold = min(options.threshold, max(options.threshold - 10, floor + 8))
        }
      }
    }
    if a > end + 1 || db > threshold { finish() }
    guard db <= threshold else { return }
    if start == nil { start = a }
    end = b
    energy += power * Double(b-a)
  }

  mutating func finish() {
    defer { start = nil; energy = 0 }
    guard let start, end-start >= options.minimum else { return }
    let extra = max(0,options.pause - options.after - options.before)
    let a = start + options.after + extra/2
    let b = end - options.before - (extra-extra/2)
    guard a < b else { return }
    result.append(QuietSection(start: start,end: end,duration: end-start,
      dbfs: Self.db(energy/Double(end-start)),cutStart: a,cutEnd: b))
  }
}

@MainActor
final class AudioAnalysisService {
  private var job: Task<(String,[QuietSection]), Error>?
  private var operation = ""
  private var cached: (AudioRequest, String, [QuietSection])?
  private let progress = OSAllocatedUnfairLock(initialState: 0.0)
  func fraction(_ id: String) -> Double { id == operation ? progress.withLock { $0 } : 0 }
  func cancel(_ id: String? = nil) { if id == nil || id == operation { job?.cancel() } }

  func analyze(_ options: AudioRequest, _ project: MovieProject, _ url: URL, folder: URL? = nil) async throws -> [QuietSection] {
    guard job == nil else {
      throw MediaFailure("Audio analysis is already running.")
    }
    guard options.projectId == project.id else {
      throw MediaFailure("Project identity mismatch for audio analysis.")
    }
    guard let resolvedAudio = try SpeechAnalysisService.resolvePrimaryAudioSource(
      project: project,
      fallbackURL: url,
      folder: folder,
      assetId: options.assetId
    ) else {
      throw MediaFailure("No readable audio track found on the project timeline.")
    }
    let sourceURL = resolvedAudio.url
    let track = resolvedAudio.trackID
    operation = options.operation
    progress.withLock { $0 = 0 }
    let meter = progress
    var normalized = options
    normalized.operation = ""
    let task = Task.detached(priority: .utility) { [cached, normalized] () throws -> (String,[QuietSection]) in
      let attributes = try FileManager.default.attributesOfItem(atPath: sourceURL.path)
      let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
      let inode = attributes[.systemFileNumber] as? NSNumber
      let size = attributes[.size] as? NSNumber
      let key = "\(sourceURL.path)|\(track.map(String.init) ?? "first")|\(inode?.uint64Value ?? 0)|\(size?.uint64Value ?? 0)|\(modified)"
      if let cached, cached.0 == normalized, cached.1 == key { return (key,cached.2) }
      return (key,try await Self.read(options,sourceURL,track,meter))
    }
    job = task
    defer { job = nil }
    let (key,sections) = try await task.value
    if task.isCancelled { throw CancellationError() }
    progress.withLock { $0 = 1 }
    cached = (normalized,key,sections)
    return sections
  }

  private nonisolated static func read(_ o: AudioRequest, _ url: URL, _ id: Int32?,
    _ progress: OSAllocatedUnfairLock<Double>) async throws -> [QuietSection] {
    let asset = AVURLAsset(url: url)
    let audioTracks = try await asset.loadTracks(withMediaType: .audio)
    let resolvedTrack = (id.flatMap { targetID in audioTracks.first(where: { $0.trackID == targetID }) }) ?? audioTracks.first
    guard let track = resolvedTrack else {
      throw MediaFailure("No readable audio track found in \(url.lastPathComponent).")
    }
    let available = try await track.load(.timeRange)
    var detector = QuietDetector(o)
    let total = Double(o.spans.reduce(Int64(0)) { $0 + $1.end - $1.start })
    var done = 0.0
    for span in o.spans {
      try Task.checkCancellation()
      let range = CMTimeRange(start: CMTime(value: span.start,timescale: 1000),
                              end: CMTime(value: span.end,timescale: 1000))
      let intersection = CMTimeRangeGetIntersection(available, otherRange: range)
      defer { done += Double(span.end-span.start) }
      guard intersection.isValid, !intersection.isEmpty else { continue }
      let reader = try AVAssetReader(asset: asset)
      reader.timeRange = intersection
      let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false])
      guard reader.canAdd(output) else { throw MediaFailure("Cannot decode audio.") }
      reader.add(output)
      guard reader.startReading() else {
        throw MediaFailure(reader.error?.localizedDescription ?? "Cannot read audio samples from \(url.lastPathComponent).")
      }
      defer { reader.cancelReading() }
      var frames = 0, sum = 0.0, first = 0.0, last = 0.0
      while let sample = output.copyNextSampleBuffer() {
        try Task.checkCancellation()
        try autoreleasepool {
          guard let block = sample.dataBuffer, let desc = sample.formatDescription,
                let fmt = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee,
                fmt.mChannelsPerFrame > 0, fmt.mSampleRate > 0 else { throw MediaFailure("Invalid PCM.") }
          let channels = Int(fmt.mChannelsPerFrame), rate = fmt.mSampleRate
          let pts = sample.presentationTimeStamp.seconds
          guard pts.isFinite else { throw MediaFailure("Invalid audio timestamp.") }
          if frames > 0 && abs(pts-last) > 0.001 { frames = 0; sum = 0; detector.finish() }
          guard sample.numSamples > 0 else { return }
          var samples = [Int16](repeating: 0,count: sample.numSamples * channels)
          let status = samples.withUnsafeMutableBytes { bytes in
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes.count, destination: bytes.baseAddress!)
          }
          guard status == noErr else { throw MediaFailure("Invalid audio block.") }
          for i in 0..<sample.numSamples {
            if frames == 0 { first = pts + Double(i)/rate }
            var peak = 0.0
            for c in 0..<channels { peak = max(peak,abs(Double(samples[i*channels+c]))/32768) }
            sum += peak*peak
            frames += 1
            if frames == Int((rate*0.020).rounded()) {
              let a = max(span.start,Int64((first*1000).rounded()))
              let b = min(span.end,Int64(((first+Double(frames)/rate)*1000).rounded()))
              detector.window(a,b,sum/Double(frames))
              frames = 0; sum = 0
            }
          }
          last = pts + Double(sample.numSamples)/rate
          let fraction = min(1,max(0,(done + last*1000 - Double(span.start))/total))
          progress.withLock { $0 = fraction }
        }
      }
      guard reader.status == .completed else {
        throw MediaFailure(reader.error?.localizedDescription ?? "Audio decode interrupted for \(url.lastPathComponent).")
      }
      if frames > 0 {
        detector.window(max(span.start,Int64((first*1000).rounded())),min(span.end,Int64((last*1000).rounded())),sum/Double(frames))
      }
      detector.finish()
    }
    return detector.result
  }
}

enum LocalCredential {
  static func token(rotate: Bool) throws -> String {
    let query: [String:Any] = [kSecClass as String:kSecClassGenericPassword,
      kSecAttrService as String:"RECedit.MCP", kSecAttrAccount as String:"loopback"]
    if SecItemCopyMatching(query as CFDictionary,nil) == errSecItemNotFound {
      // Saved under the app's old name. Renaming it keeps connected clients signed in.
      let old = query.merging([kSecAttrService as String:"FrameCast.MCP"]) { _,b in b }
      SecItemUpdate(old as CFDictionary,[kSecAttrService as String:"RECedit.MCP"] as CFDictionary)
    }
    var read = query
    read[kSecReturnData as String] = true
    var data: CFTypeRef?
    let status = SecItemCopyMatching(read as CFDictionary,&data)
    if status == errSecSuccess, !rotate, let bytes = data as? Data, bytes.count == 32 {
      return bytes.base64EncodedString()
    }
    guard status == errSecItemNotFound || status == errSecSuccess else { throw MediaFailure("Keychain unavailable.") }
    var bytes = [UInt8](repeating:0,count:32)
    guard SecRandomCopyBytes(kSecRandomDefault,32,&bytes) == errSecSuccess else { throw MediaFailure("Credential generation failed.") }
    let value = [kSecValueData as String:Data(bytes)]
    let saved = status == errSecSuccess ? SecItemUpdate(query as CFDictionary,value as CFDictionary)
      : SecItemAdd(query.merging(value) { _,b in b } as CFDictionary,nil)
    guard saved == errSecSuccess else { throw MediaFailure("Cannot store credential in Keychain.") }
    return Data(bytes).base64EncodedString()
  }
}
