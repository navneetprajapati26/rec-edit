import Foundation

/// Integrated loudness after ITU-R BS.1770-4, for interleaved stereo at 48 kHz.
struct LoudnessMeter {
  static let rate = 48_000
  /// 100 ms. Four of them make one 400 ms block, so blocks overlap by 75%.
  private static let stepFrames = rate / 10

  /// The two K-weighting filters of the standard, for one channel.
  private struct KFilter {
    var a1 = 0.0, a2 = 0.0, b1 = 0.0, b2 = 0.0

    mutating func next(_ x: Double) -> Double {
      // High shelf: the effect of the head.
      let shelf = 1.53512485958697 * x + a1
      a1 = -2.69169618940638 * x + 1.69065929318241 * shelf + a2
      a2 = 1.19839281085285 * x - 0.73248077421585 * shelf
      // High pass.
      let y = shelf + b1
      b1 = -2 * shelf + 1.99004745483398 * y + b2
      b2 = shelf - 0.99007225036621 * y
      return y
    }
  }

  private var left = KFilter()
  private var right = KFilter()
  private var energy = 0.0
  private var frames = 0
  private var steps: [Double] = []
  /// Largest sample, where 1 is full scale.
  private(set) var peak: Float = 0

  mutating func add(_ samples: UnsafeBufferPointer<Float>) {
    for i in stride(from: 0, to: samples.count - 1, by: 2) {
      peak = max(peak, abs(samples[i]), abs(samples[i + 1]))
      let l = left.next(Double(samples[i]))
      let r = right.next(Double(samples[i + 1]))
      energy += l * l + r * r
      frames += 1
      if frames == Self.stepFrames {
        steps.append(energy / Double(frames))
        energy = 0
        frames = 0
      }
    }
  }

  /// Loudness in LUFS. Nil for silence or for sound shorter than one block.
  var integrated: Double? {
    guard steps.count >= 4 else { return nil }
    func loudness(_ energy: Double) -> Double { -0.691 + 10 * log10(energy) }
    func mean(_ values: [Double]) -> Double { values.reduce(0, +) / Double(values.count) }
    let blocks = (3..<steps.count).map { mean(Array(steps[($0 - 3)...$0])) }
    let audible = blocks.filter { loudness($0) > -70 }
    guard !audible.isEmpty else { return nil }
    let gate = loudness(mean(audible)) - 10
    let loud = audible.filter { loudness($0) > gate }
    return loud.isEmpty ? nil : loudness(mean(loud))
  }
}

/// Measures a mix first, then brings it to a target with one constant gain. Peaks that would pass
/// -1 dBFS are turned down just before they start, so a few loud moments do not hold back the rest.
struct LoudnessLeveler {
  static let targets = -30.0 ... -8.0
  static let ceiling = Float(pow(10, -1.0 / 20))
  /// More would mostly raise noise.
  static let maxGainDb = 40.0
  /// 5 ms.
  static let blockFrames = 240
  private static let attack: Float = 0.1
  private static let release: Float = 0.02

  private(set) var source = LoudnessMeter()
  private(set) var result = LoudnessMeter()
  private(set) var gain: Float = 1
  private var peaks: [Float] = []
  /// Limiter level where each block starts. Empty when no peak needs it.
  private var levels: [Float] = []

  mutating func measure(_ samples: UnsafeBufferPointer<Float>, at firstFrame: Int) {
    source.add(samples)
    for i in 0..<(samples.count / 2) where firstFrame + i >= 0 {
      let block = (firstFrame + i) / Self.blockFrames
      while peaks.count <= block { peaks.append(0) }
      peaks[block] = max(peaks[block], abs(samples[2 * i]), abs(samples[2 * i + 1]))
    }
  }

  /// Sets the gain. Returns false when there is nothing to measure, as in silence.
  mutating func prepare(target: Double) -> Bool {
    guard let loudness = source.integrated else { return false }
    gain = Float(pow(10, min(Self.maxGainDb, target - loudness) / 20))
    guard source.peak * gain > Self.ceiling else { return true }
    let allowed = peaks.map { min(1, Self.ceiling / max($0 * gain, .leastNormalMagnitude)) }
    // Each border gets the lower of its two blocks, then slopes lead down to it and back up.
    levels = (0...allowed.count).map { min(allowed[max(0, $0 - 1)], allowed[min($0, allowed.count - 1)]) }
    for i in 1..<levels.count { levels[i] = min(levels[i], levels[i - 1] + Self.release) }
    for i in (0..<(levels.count - 1)).reversed() { levels[i] = min(levels[i], levels[i + 1] + Self.attack) }
    return true
  }

  mutating func apply(_ samples: UnsafeMutableBufferPointer<Float>, at firstFrame: Int) {
    for i in 0..<(samples.count / 2) {
      var level = gain
      let frame = max(0, firstFrame + i)
      let block = frame / Self.blockFrames
      if block + 1 < levels.count {
        let part = Float(frame % Self.blockFrames) / Float(Self.blockFrames)
        level *= levels[block] + (levels[block + 1] - levels[block]) * part
      }
      for channel in 0...1 {
        samples[2 * i + channel] = max(-Self.ceiling, min(Self.ceiling, samples[2 * i + channel] * level))
      }
    }
    result.add(UnsafeBufferPointer(samples))
  }
}
