import CryptoKit
import Foundation

/// The phone camera link, version 1. Kotlin has the same rules in PhoneLinkProtocol.kt;
/// both are checked by test/fixtures/phone_link_v1.json.
///
/// On the wire every packet is a 4-byte length and its bytes. The first packet in each
/// direction is an open greeting. Everything after that is sealed with AES-GCM.
enum PhoneLinkProtocol {
  static let version: UInt8 = 1
  static let magic = Data("RCAM".utf8)
  static let maxPacket = 4 << 20
  static let maxGreeting = 64

  /// Two keys, one per direction, so both sides can count from zero.
  static func keys(qrKey: Data, session: Data, phoneRandom: Data, laptopRandom: Data)
    -> (phone: SymmetricKey, laptop: SymmetricKey) {
    let bytes = HKDF<SHA256>.deriveKey(
      inputKeyMaterial: SymmetricKey(data: qrKey), salt: phoneRandom + laptopRandom,
      info: Data("recedit-camera v1".utf8) + session, outputByteCount: 64
    ).withUnsafeBytes { Data($0) }
    return (SymmetricKey(data: bytes.prefix(32)), SymmetricKey(data: bytes.suffix(32)))
  }

  /// What a phone uses to come back after a dropped link, instead of the code. Only the phone
  /// that paired can work it out: a picture of the code is not enough.
  static func comeback(qrKey: Data, session: Data, phoneRandom: Data, laptopRandom: Data)
    -> (session: Data, key: Data) {
    let bytes = HKDF<SHA256>.deriveKey(
      inputKeyMaterial: SymmetricKey(data: qrKey), salt: phoneRandom + laptopRandom,
      info: Data("recedit-comeback v1".utf8) + session, outputByteCount: 40
    ).withUnsafeBytes { Data($0) }
    return (Data(bytes.prefix(8)), Data(bytes.suffix(32)))
  }

  static func packet(_ body: Data) -> Data { Data(bigEndian: UInt32(body.count)) + body }
}

/// Seals or opens the packets of one direction. The counter is never sent: a repeated,
/// missing or reordered packet fails to open, and the link closes.
struct PhoneLinkCipher {
  let key: SymmetricKey
  var counter: UInt64 = 0

  private mutating func nonce() throws -> AES.GCM.Nonce {
    defer { counter += 1 }
    return try AES.GCM.Nonce(data: Data(count: 4) + Data(bigEndian: counter))
  }

  mutating func seal(_ plain: Data) throws -> Data {
    let box = try AES.GCM.seal(plain, using: key, nonce: nonce())
    return box.ciphertext + box.tag
  }

  mutating func open(_ sealed: Data) throws -> Data {
    guard sealed.count >= 16 else { throw MediaFailure("Damaged packet from the phone.") }
    let box = try AES.GCM.SealedBox(
      nonce: nonce(), ciphertext: sealed.dropLast(16), tag: sealed.suffix(16))
    return try AES.GCM.open(box, using: key)
  }
}

enum PhoneMessage: Equatable {
  case hello(String)
  case config(width: Int, height: Int, rotation: Int, sps: Data, pps: Data)
  /// H.264 data with a 4-byte length before each unit.
  case video(number: UInt32, captureUs: Int64, key: Bool, data: Data)
  case ping(sentUs: Int64)
  case pong(sentUs: Int64, phoneUs: Int64)
  case control(op: UInt8, value: UInt32)
  case bye

  static let keyFrame = PhoneMessage.control(op: 1, value: 0)
  /// Front to back, or back to front.
  static let switchCamera = PhoneMessage.control(op: 2, value: 0)

  var data: Data {
    switch self {
    case .hello(let name): return Data([1]) + Data(name.utf8)
    case .config(let width, let height, let rotation, let sps, let pps):
      return Data([2]) + Data(bigEndian: UInt16(width)) + Data(bigEndian: UInt16(height))
        + Data(bigEndian: UInt16(rotation)) + Data(bigEndian: UInt16(sps.count)) + sps
        + Data(bigEndian: UInt16(pps.count)) + pps
    case .video(let number, let captureUs, let key, let data):
      return Data([3]) + Data(bigEndian: number) + Data(bigEndian: captureUs) + Data([key ? 1 : 0]) + data
    case .ping(let sent): return Data([4]) + Data(bigEndian: sent)
    case .pong(let sent, let phone): return Data([5]) + Data(bigEndian: sent) + Data(bigEndian: phone)
    case .control(let op, let value): return Data([6, op]) + Data(bigEndian: value)
    case .bye: return Data([8])
    }
  }

  /// Returns nil for a type this version does not know, and throws for damaged ones.
  static func parse(_ data: Data) throws -> PhoneMessage? {
    var reader = Reader(data: data)
    switch try reader.number(UInt8.self) {
    case 1: return .hello(String(decoding: reader.rest().prefix(200), as: UTF8.self))
    case 2:
      let width = Int(try reader.number(UInt16.self)), height = Int(try reader.number(UInt16.self))
      let rotation = Int(try reader.number(UInt16.self))
      let sps = try reader.bytes(Int(reader.number(UInt16.self)))
      let pps = try reader.bytes(Int(reader.number(UInt16.self)))
      guard [0, 90, 180, 270].contains(rotation), (16...4096).contains(width),
            (16...4096).contains(height), !sps.isEmpty, !pps.isEmpty else { throw Reader.damaged }
      return .config(width: width, height: height, rotation: rotation, sps: sps, pps: pps)
    case 3:
      return .video(number: try reader.number(UInt32.self), captureUs: try reader.number(Int64.self),
                    key: try reader.number(UInt8.self) == 1, data: reader.rest())
    case 4: return .ping(sentUs: try reader.number(Int64.self))
    case 5: return .pong(sentUs: try reader.number(Int64.self), phoneUs: try reader.number(Int64.self))
    case 6: return .control(op: try reader.number(UInt8.self), value: try reader.number(UInt32.self))
    case 8: return .bye
    default: return nil
    }
  }

  private struct Reader {
    static let damaged = MediaFailure("Damaged message from the phone.")
    let data: Data
    var offset = 0

    mutating func bytes(_ count: Int) throws -> Data {
      guard count <= data.count - offset else { throw Self.damaged }
      defer { offset += count }
      // Copied, so indexes start at zero.
      return Data(data.dropFirst(offset).prefix(count))
    }

    mutating func number<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
      try bytes(MemoryLayout<T>.size).reduce(T.zero) { value, byte in
        (T.bitWidth > 8 ? value << 8 : 0) | T(truncatingIfNeeded: byte)
      }
    }

    mutating func rest() -> Data { defer { offset = data.count }; return Data(data.dropFirst(offset)) }
  }
}

/// Converts phone clock times to laptop clock times. The reply that came back fastest
/// has the smallest error, so its difference is used.
struct PhoneClock {
  private var samples: [(roundTrip: Int64, difference: Int64)] = []

  mutating func add(sentUs: Int64, phoneUs: Int64, receivedUs: Int64) {
    guard receivedUs >= sentUs else { return }
    // About ten seconds of pings: old enough to be steady, new enough to follow drift.
    if samples.count == 40 { samples.removeFirst() }
    samples.append((receivedUs - sentUs, phoneUs - (sentUs + (receivedUs - sentUs) / 2)))
  }

  func laptopUs(_ phoneUs: Int64) -> Int64? {
    samples.min { $0.roundTrip < $1.roundTrip }.map { phoneUs - $0.difference }
  }
}

extension Data {
  init<T: FixedWidthInteger>(bigEndian value: T) {
    self = Swift.withUnsafeBytes(of: value.bigEndian) { Data($0) }
  }
}
