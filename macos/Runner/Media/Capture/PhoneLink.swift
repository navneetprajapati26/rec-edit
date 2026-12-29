import AVFoundation
import CryptoKit
import Foundation
import Network

/// The byte stream to one phone. Tests supply their own, because the app sandbox does not
/// allow outgoing connections.
protocol PhoneConnection: AnyObject {
  func start(on queue: DispatchQueue, failed: @escaping () -> Void)
  /// Exactly count bytes, or nil when the stream ended.
  func read(_ count: Int, _ done: @escaping (Data?) -> Void)
  func write(_ data: Data)
  /// Sends what is still waiting, then closes.
  func finish()
  func cancel()
}

private final class NetworkPhoneConnection: PhoneConnection {
  private let connection: NWConnection
  init(_ connection: NWConnection) { self.connection = connection }

  func start(on queue: DispatchQueue, failed: @escaping () -> Void) {
    connection.stateUpdateHandler = { if case .failed = $0 { failed() } }
    connection.start(queue: queue)
  }

  func read(_ count: Int, _ done: @escaping (Data?) -> Void) {
    connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, _ in
      done(data?.count == count ? data : nil)
    }
  }

  func write(_ data: Data) { connection.send(content: data, completion: .contentProcessed { _ in }) }

  func finish() {
    connection.send(content: nil, contentContext: .finalMessage, isComplete: true,
                    completion: .contentProcessed { [connection] _ in connection.cancel() })
  }

  func cancel() { connection.cancel() }
}

/// Waits for one phone, checks it knows the key in the QR code, and receives its camera.
///
/// The port is open only while the code is shown: it closes when a phone is accepted, when
/// the code expires or when pairing is cancelled. When the link drops it opens again for a
/// short time, for the same phone only. All state is confined to queue.
final class PhoneLink: @unchecked Sendable {
  typealias Report = @Sendable (PhoneLinkStatus) -> Void

  private struct Offer {
    let session: Data
    let key: Data
    var listener: NWListener?
  }

  /// The phone that paired, kept while it may come back.
  private struct Pairing {
    let cameraID: String
    let name: String
    let session: Data
    let key: Data
    let port: NWEndpoint.Port
  }

  /// One TCP connection, before or after it proves it knows the key.
  private final class Peer {
    let connection: PhoneConnection
    var incoming: PhoneLinkCipher?
    var outgoing: PhoneLinkCipher?
    var accepted = false
    var comeback: (session: Data, key: Data)?
    init(_ connection: PhoneConnection) { self.connection = connection }
  }

  private let queue = DispatchQueue(label: "RECedit.phoneLink", qos: .userInitiated)
  private let lifetime: TimeInterval
  private let silence: TimeInterval
  private let patience: TimeInterval
  private var offer: Offer?
  private var waiting: [ObjectIdentifier: Peer] = [:]
  private var phone: Peer?
  private var pairing: Pairing?
  private var clock = PhoneClock()
  private var lastPacket = DispatchTime.now()
  private var pinger: DispatchSourceTimer?
  private var generation = 0
  #if DEBUG
  private var late: [Int] = []
  #endif
  private var current = PhoneLinkStatus(state: .idle)
  var report: Report?
  private(set) lazy var source = PhoneCameraSource { [weak self] in
    self?.queue.async { self?.send(.keyFrame) }
  }

  /// Seconds: how long a code works, when a silent phone counts as gone, how long it may return.
  init(lifetime: TimeInterval = 120, silence: TimeInterval = 4, patience: TimeInterval = 120) {
    self.lifetime = lifetime
    self.silence = silence
    self.patience = patience
  }

  static func isPhone(_ cameraID: String) -> Bool { cameraID.hasPrefix("phone:") }

  static func random(_ count: Int) -> Data {
    SymmetricKey(size: .init(bitCount: count * 8)).withUnsafeBytes { Data($0) }
  }

  /// IPv4 addresses a phone on the same network can reach. VPN interfaces are left out.
  static func addresses() -> [String] {
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0 else { return [] }
    defer { freeifaddrs(list) }
    var found: [String] = []
    for item in sequence(first: list, next: { $0?.pointee.ifa_next }) {
      guard let entry = item?.pointee, let address = entry.ifa_addr,
            address.pointee.sa_family == UInt8(AF_INET),
            entry.ifa_flags & UInt32(IFF_UP | IFF_RUNNING) == UInt32(IFF_UP | IFF_RUNNING) else { continue }
      let name = String(cString: entry.ifa_name)
      guard name.hasPrefix("en") || name.hasPrefix("bridge") else { continue }
      var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
      guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                        nil, 0, NI_NUMERICHOST) == 0 else { continue }
      let text = String(cString: host)
      if !text.hasPrefix("169.254."), !found.contains(text) { found.append(text) }
    }
    return Array(found.prefix(4))
  }

  var status: PhoneLinkStatus { queue.sync { current } }

  /// The paired phone as a camera, also while it is coming back, or nil.
  var camera: CameraDevice? {
    let now = status
    guard now.state == .connected || now.state == .reconnecting, let id = now.cameraId else { return nil }
    return CameraDevice(id: id, name: now.deviceName ?? "Phone")
  }

  func startPairing(hosts: [String] = PhoneLink.addresses()) async throws -> PhoneLinkStatus {
    guard !hosts.isEmpty else {
      throw MediaFailure("This Mac is not on a network. Connect it to Wi-Fi or to your phone's hotspot.")
    }
    return try await withCheckedThrowingContinuation { reply in
      queue.async {
        self.close(sayGoodbye: true)
        self.generation += 1
        let turn = self.generation
        let listener: NWListener
        do { listener = try self.makeListener() } catch {
          reply.resume(throwing: error)
          return
        }
        let offer = Offer(session: Self.random(8), key: Self.random(32), listener: listener)
        self.offer = offer
        var answered = false
        listener.stateUpdateHandler = { [weak self] state in
          guard let self else { return }
          switch state {
          case .ready where !answered:
            answered = true
            guard turn == self.generation, let port = listener.port?.rawValue else {
              reply.resume(throwing: MediaFailure("Pairing was cancelled."))
              return
            }
            let hex = offer.session.map { String(format: "%02x", $0) }.joined()
            let key = offer.key.base64EncodedString().replacingOccurrences(of: "+", with: "-")
              .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
            let code = "recedit://camera?v=\(PhoneLinkProtocol.version)&s=\(hex)&k=\(key)"
              + "&h=\(hosts.joined(separator: ","))&p=\(port)"
            self.update(PhoneLinkStatus(state: .waiting, code: code, expiresInMs: Int64(self.lifetime * 1000)))
            reply.resume(returning: self.current)
            self.queue.asyncAfter(deadline: .now() + self.lifetime) {
              guard turn == self.generation, self.phone == nil else { return }
              self.close()
              self.update(PhoneLinkStatus(state: .expired))
            }
          case .failed(let error):
            if !answered { answered = true; reply.resume(throwing: error); return }
            guard turn == self.generation, self.phone == nil else { return }
            self.close()
            self.update(PhoneLinkStatus(state: .idle, message: error.localizedDescription))
          case .cancelled where !answered:
            answered = true
            reply.resume(throwing: MediaFailure("Pairing was cancelled."))
          default: break
          }
        }
        listener.start(queue: self.queue)
      }
    }
  }

  func switchCamera() { queue.async { self.send(.switchCamera) } }

  func disconnect() async {
    await withCheckedContinuation { reply in
      queue.async {
        self.close(sayGoodbye: true)
        self.update(PhoneLinkStatus(state: .idle))
        reply.resume()
      }
    }
  }

  // MARK: - Everything below runs on queue

  private func update(_ next: PhoneLinkStatus) {
    current = next
    report?(next)
  }

  private func makeListener(port: NWEndpoint.Port = .any) throws -> NWListener {
    let tcp = NWProtocolTCP.Options()
    tcp.noDelay = true
    tcp.enableKeepalive = true
    let parameters = NWParameters(tls: nil, tcp: tcp)
    // A returning phone finds the same port, which the lost connection may still hold.
    parameters.allowLocalEndpointReuse = true
    // IPv4 only, like the addresses in the code. With IPv6 on, macOS drops connections from
    // other devices unless a sandboxed app may also open outgoing connections.
    (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
    let listener = try NWListener(using: parameters, on: port)
    listener.newConnectionHandler = { [weak self] in self?.receive(NetworkPhoneConnection($0)) }
    return listener
  }

  private func closeOffer() {
    offer?.listener?.cancel()
    offer = nil
    waiting.values.forEach { $0.connection.cancel() }
    waiting.removeAll()
  }

  private func close(sayGoodbye: Bool = false) {
    generation += 1
    closeOffer()
    pinger?.cancel()
    pinger = nil
    clock = PhoneClock()
    guard pairing != nil else { return }
    pairing = nil
    if sayGoodbye { send(.bye) }
    phone?.connection.finish()
    phone = nil
    source.disconnected("Phone disconnected")
  }

  /// The user stopped on the phone, or it did not come back in time.
  private func leave() {
    let name = pairing?.name
    close()
    update(PhoneLinkStatus(state: .lost, deviceName: name,
                           message: "The phone disconnected. Show a new code to connect it again."))
  }

  /// The link broke. Opens the same port again, for the same phone only.
  private func waitForPhone(_ pairing: Pairing) {
    generation += 1
    let turn = generation
    pinger?.cancel()
    pinger = nil
    clock = PhoneClock()
    phone = nil
    offer = Offer(session: pairing.session, key: pairing.key)
    listen(pairing.port, turn)
    update(PhoneLinkStatus(state: .reconnecting, cameraId: pairing.cameraID, deviceName: pairing.name))
    queue.asyncAfter(deadline: .now() + patience) { [weak self] in
      guard let self, turn == self.generation, self.phone == nil else { return }
      self.leave()
    }
  }

  private func listen(_ port: NWEndpoint.Port, _ turn: Int) {
    guard turn == generation, offer != nil else { return }
    func again() { queue.asyncAfter(deadline: .now() + 1) { [weak self] in self?.listen(port, turn) } }
    // The port can still be busy for a moment, or this Mac has no network itself.
    guard let listener = try? makeListener(port: port) else { again(); return }
    offer?.listener = listener
    listener.stateUpdateHandler = { [weak listener] state in
      if case .failed = state { listener?.cancel(); again() }
    }
    listener.start(queue: queue)
  }

  private func drop(_ peer: Peer) {
    waiting[ObjectIdentifier(peer)] = nil
    peer.connection.cancel()
    if peer === phone, let pairing { waitForPhone(pairing) }
  }

  /// For tests: the same path a connection to the port takes.
  func join(_ connection: PhoneConnection) { queue.async { self.receive(connection) } }

  private func receive(_ connection: PhoneConnection) {
    // Strangers on the network must not be able to pile up connections.
    guard offer != nil, waiting.count < 4 else { connection.cancel(); return }
    let peer = Peer(connection)
    waiting[ObjectIdentifier(peer)] = peer
    connection.start(on: queue) { [weak self, weak peer] in
      if let peer { self?.drop(peer) }
    }
    queue.asyncAfter(deadline: .now() + 5) { [weak self, weak peer] in
      if let peer, !peer.accepted { self?.drop(peer) }
    }
    read(peer, 4) { [weak self] in self?.length($0, peer) }
  }

  private func read(_ peer: Peer, _ count: Int, _ next: @escaping (Data) -> Void) {
    peer.connection.read(count) { [weak self] data in
      guard let self, peer === self.phone || self.waiting[ObjectIdentifier(peer)] != nil else { return }
      guard let data else { self.drop(peer); return }
      next(data)
    }
  }

  private func length(_ header: Data, _ peer: Peer) {
    let count = header.reduce(0) { $0 << 8 | Int($1) }
    let limit = peer.accepted ? PhoneLinkProtocol.maxPacket
      : peer.incoming == nil ? PhoneLinkProtocol.maxGreeting : 1024
    guard count > 0, count <= limit else { drop(peer); return }
    read(peer, count) { [weak self] body in
      guard let self else { return }
      do { try self.packet(body, peer) } catch { self.drop(peer); return }
      if peer === self.phone || self.waiting[ObjectIdentifier(peer)] != nil {
        self.read(peer, 4) { self.length($0, peer) }
      }
    }
  }

  private func packet(_ body: Data, _ peer: Peer) throws {
    guard peer.incoming != nil else { greet(body, peer); return }
    let plain = try peer.incoming!.open(body)
    let message = try PhoneMessage.parse(plain)
    guard peer.accepted else {
      // The packet opened, so this phone read the code.
      guard case .hello(let name) = message else { throw MediaFailure("Unexpected first message.") }
      accept(peer, name)
      return
    }
    lastPacket = .now()
    switch message {
    case .config(_, _, let rotation, let sps, let pps):
      source.configure(rotation: rotation, sps: sps, pps: pps)
    case .video(_, let captureUs, let key, let data):
      let now = Self.nowUs
      // Never later than now: a wrong clock must not freeze the picture.
      let time = min(clock.laptopUs(captureUs) ?? now, now)
      source.video(data, key: key, at: CMTime(value: time, timescale: 1_000_000))
      #if DEBUG
      late.append(Int((now - time) / 1000))
      if late.count == 300 {
        late.sort()
        NSLog("Phone frames arrive after %d ms, 99%% within %d ms, worst %d ms", late[150], late[297], late[299])
        late.removeAll()
      }
      #endif
    case .pong(let sent, let phone):
      clock.add(sentUs: sent, phoneUs: phone, receivedUs: Self.nowUs)
    case .bye: leave()
    default: break
    }
  }

  private static var nowUs: Int64 {
    CMTimeConvertScale(FrameSynchronizer.now, timescale: 1_000_000, method: .default).value
  }

  /// Greeting: "RCAM", version, session, random. The reply has no session.
  private func greet(_ body: Data, _ peer: Peer) {
    let magic = PhoneLinkProtocol.magic
    guard let offer, body.count == 29, body.prefix(4) == magic, body.dropFirst(5).prefix(8) == offer.session else {
      drop(peer)
      return
    }
    let theirs = body[body.startIndex + 4], ours = PhoneLinkProtocol.version
    let random = Self.random(16)
    peer.connection.write(PhoneLinkProtocol.packet(magic + Data([ours]) + random))
    guard theirs == ours else {
      let place = theirs > ours ? "this Mac" : "your phone"
      update(PhoneLinkStatus(state: current.state, code: current.code, expiresInMs: current.expiresInMs,
                             message: "Update RECedit on \(place), then scan again."))
      return
    }
    let keys = PhoneLinkProtocol.keys(qrKey: offer.key, session: offer.session,
                                      phoneRandom: Data(body.suffix(16)), laptopRandom: random)
    peer.comeback = PhoneLinkProtocol.comeback(qrKey: offer.key, session: offer.session,
                                               phoneRandom: Data(body.suffix(16)), laptopRandom: random)
    peer.incoming = PhoneLinkCipher(key: keys.phone)
    peer.outgoing = PhoneLinkCipher(key: keys.laptop)
  }

  private func accept(_ peer: Peer, _ name: String) {
    guard let offer else { return }
    if pairing == nil, let comeback = peer.comeback {
      let clean = name.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
      pairing = Pairing(
        cameraID: "phone:" + offer.session.map { String(format: "%02x", $0) }.joined(),
        name: clean.isEmpty ? "Phone" : String(clean.prefix(60)),
        session: comeback.session, key: comeback.key, port: offer.listener?.port ?? .any)
    }
    peer.accepted = true
    waiting[ObjectIdentifier(peer)] = nil
    phone = peer
    // One code, one phone: this closes the port and refuses everyone else.
    closeOffer()
    send(.hello(Host.current().localizedName ?? "Mac"))
    lastPacket = .now()
    let timer = DispatchSource.makeTimerSource(queue: queue)
    timer.schedule(deadline: .now(), repeating: .milliseconds(250))
    timer.setEventHandler { [weak self] in
      guard let self, let phone = self.phone else { return }
      let quiet = Double(DispatchTime.now().uptimeNanoseconds - self.lastPacket.uptimeNanoseconds) / 1e9
      if quiet > self.silence { self.drop(phone) } else { self.send(.ping(sentUs: Self.nowUs)) }
    }
    pinger = timer
    timer.resume()
    source.reconnected()
    update(PhoneLinkStatus(state: .connected, cameraId: pairing?.cameraID, deviceName: pairing?.name))
  }

  private func send(_ message: PhoneMessage) {
    guard let phone, let sealed = try? phone.outgoing?.seal(message.data) else { return }
    phone.connection.write(PhoneLinkProtocol.packet(sealed))
  }
}
