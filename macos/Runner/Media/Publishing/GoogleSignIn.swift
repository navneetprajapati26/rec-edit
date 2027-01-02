import CryptoKit
import Foundation
import Network
import Security

/// The sign-in client of the user's own Google Cloud project, from the file Google lets them download.
struct GoogleClient: Codable, Equatable {
  let id: String
  let secret: String?

  init(file: Data) throws {
    struct Client: Decodable {
      let client_id: String
      let client_secret: String?
    }
    struct File: Decodable {
      let installed: Client?
      let web: Client?
    }
    let found = try? JSONDecoder().decode(File.self, from: file)
    if found?.web != nil {
      throw MediaFailure("This file is for a web application. In Google Cloud, create a client of the type Desktop app.")
    }
    guard let client = found?.installed, client.client_id.hasSuffix(".apps.googleusercontent.com") else {
      throw MediaFailure("This is not the file from Google. Choose the JSON file you downloaded after creating a Desktop app client.")
    }
    // The addresses in the file are ignored: RECedit only talks to the fixed ones below.
    id = client.client_id
    secret = client.client_secret
  }
}

/// One sign-in: a new secret (PKCE) and a new state for every attempt.
struct SignInRequest {
  static let upload = "https://www.googleapis.com/auth/youtube.upload"
  static let read = "https://www.googleapis.com/auth/youtube.readonly"
  /// Google has no smaller access for changing a video. RECedit only changes the publishing time with it.
  static let edit = "https://www.googleapis.com/auth/youtube.force-ssl"
  static let scope = "\(upload) \(read) \(edit)"
  let verifier: String
  let state: String
  private let service: String

  init(service: String = "Google") throws {
    self.service = service
    verifier = try Self.random()
    state = try Self.random()
  }

  private static func random() throws -> String {
    var bytes = [UInt8](repeating: 0, count: 32)
    guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
      throw MediaFailure("Could not prepare the sign-in.")
    }
    return base64URL(Data(bytes))
  }

  static func base64URL(_ data: Data) -> String {
    data.base64EncodedString()
      .replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
  }

  func page(client: GoogleClient, redirect: String) -> URL {
    var parts = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
    parts.queryItems = [
      "client_id": client.id,
      "redirect_uri": redirect,
      "response_type": "code",
      "scope": Self.scope,
      "code_challenge": Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8)))),
      "code_challenge_method": "S256",
      "state": state,
      "access_type": "offline",
      "prompt": "select_account consent",
    ].map { URLQueryItem(name: $0.key, value: $0.value) }
    return parts.url!
  }

  /// Reads the first line of the browser's request. Nil when it is not the answer to this sign-in.
  func code(from request: String) throws -> String? {
    let line = request.prefix { $0 != "\r\n" && $0 != "\n" }.split(separator: " ")
    guard line.count == 3, line[0] == "GET",
          let items = URLComponents(string: String(line[1]))?.queryItems else { return nil }
    func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
    guard value("state") == state else { return nil }
    if let problem = value("error") {
      throw MediaFailure(["access_denied", "user_cancelled_login", "user_cancelled_authorize"].contains(problem)
        ? "Access was not allowed in the browser. Connect again when you are ready."
        : "\(service) refused the sign-in (\(problem.prefix(80))).")
    }
    return value("code")
  }
}

/// Waits for the browser's answer on 127.0.0.1, which only this Mac can reach, and closes after it.
final class SignInReceiver: @unchecked Sendable {
  private let queue = DispatchQueue(label: "RECedit.signIn")
  private let request: SignInRequest
  private let listener: NWListener
  private let ports = AsyncThrowingStream<UInt16, Error>.makeStream()
  private let codes = AsyncThrowingStream<String, Error>.makeStream()

  /// Without a [port] the Mac chooses a free one.
  init(_ request: SignInRequest, port: UInt16? = nil) throws {
    self.request = request
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: port.flatMap(NWEndpoint.Port.init(rawValue:)) ?? .any)
    // A second sign-in right after the first one needs the same port again.
    parameters.allowLocalEndpointReuse = port != nil
    listener = try NWListener(using: parameters)
  }

  /// Returns the address where the browser must bring the answer.
  func start() async throws -> String {
    listener.stateUpdateHandler = { [weak self] state in
      guard let self else { return }
      switch state {
      case .ready: ports.continuation.yield(listener.port?.rawValue ?? 0)
      case .failed(let error): ports.continuation.finish(throwing: error)
      case .cancelled: ports.continuation.finish()
      default: break
      }
    }
    listener.newConnectionHandler = { [weak self] connection in
      guard let self else { return connection.cancel() }
      connection.start(queue: queue)
      read(connection, Data())
      queue.asyncAfter(deadline: .now() + 10) { connection.cancel() }
    }
    listener.start(queue: queue)
    for try await port in ports.stream where port != 0 { return "http://127.0.0.1:\(port)" }
    throw CancellationError()
  }

  func code(timeout: TimeInterval = 300) async throws -> String {
    queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
      self?.codes.continuation.finish(throwing: MediaFailure("The sign-in took too long. Connect again."))
    }
    for try await code in codes.stream { return code }
    throw CancellationError()
  }

  func close() { listener.cancel() }

  private func read(_ connection: NWConnection, _ before: Data) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, done, error in
      guard let self, error == nil else { return connection.cancel() }
      let all = before + (data ?? Data())
      if let text = String(data: all, encoding: .utf8), text.contains("\r\n\r\n") {
        answer(connection, text)
      } else if done || all.count > 16384 {
        connection.cancel()
      } else {
        read(connection, all)
      }
    }
  }

  private func answer(_ connection: NWConnection, _ text: String) {
    var message = "You can close this tab and go back to RECedit."
    var status = "200 OK"
    do {
      if let code = try request.code(from: text) {
        codes.continuation.yield(code)
      } else {
        // For example the browser asking for an icon.
        status = "404 Not Found"
        message = "Nothing here."
      }
    } catch {
      message = "Not connected. Go back to RECedit to try again."
      codes.continuation.finish(throwing: error)
    }
    let page = "<!doctype html><meta charset=\"utf-8\"><title>RECedit</title>"
      + "<body style=\"font:18px -apple-system,sans-serif;margin:20vh auto;text-align:center\">\(message)</body>"
    let reply = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\n"
      + "Content-Length: \(page.utf8.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n\(page)"
    connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
  }
}

protocol SecretStore: Sendable {
  func has(_ name: String) throws -> Bool
  func read(_ name: String) throws -> Data?
  func save(_ value: Data, as name: String) throws
  func delete(_ name: String) throws
}

struct KeychainStore: SecretStore {
  let service: String

  private func query(_ name: String) -> [String: Any] {
    [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: name]
  }

  /// Does not open the secret, so macOS never asks for a password here. The app calls this when it starts.
  func has(_ name: String) throws -> Bool {
    let status = SecItemCopyMatching(query(name) as CFDictionary, nil)
    guard status == errSecSuccess || status == errSecItemNotFound else { throw MediaFailure("Keychain unavailable.") }
    return status == errSecSuccess
  }

  func read(_ name: String) throws -> Data? {
    var found: CFTypeRef?
    let status = SecItemCopyMatching(
      query(name).merging([kSecReturnData as String: true]) { _, new in new } as CFDictionary, &found)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess else { throw MediaFailure("Keychain unavailable.") }
    return found as? Data
  }

  func save(_ value: Data, as name: String) throws {
    let data = [kSecValueData as String: value]
    var status = SecItemUpdate(query(name) as CFDictionary, data as CFDictionary)
    if status == errSecItemNotFound {
      status = SecItemAdd(query(name).merging(data) { _, new in new } as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw MediaFailure("Could not save the connection in the Keychain.") }
  }

  func delete(_ name: String) throws {
    let status = SecItemDelete(query(name) as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw MediaFailure("Could not remove the connection from the Keychain.")
    }
  }
}

/// Keeps the connection to one Google account and hands out short-lived access tokens.
actor GoogleConnection {
  private let store: SecretStore
  private let session: URLSession
  private var access: (token: String, expires: Date)?

  init(store: SecretStore = KeychainStore(service: "RECedit.YouTube"), session: URLSession = .publishing) {
    self.store = store
    self.session = session
  }

  private func client() throws -> GoogleClient? {
    try store.read("client").flatMap { try? JSONDecoder().decode(GoogleClient.self, from: $0) }
  }

  func status() throws -> (hasClient: Bool, connected: Bool, canRead: Bool, canEdit: Bool) {
    let hasClient = try store.has("client")
    let connected = try hasClient && store.has("refreshToken")
    return (hasClient, connected, try connected && store.has("canRead"), try connected && store.has("canEdit"))
  }

  /// A connection belongs to the client it was made with, so another client ends it.
  func use(_ new: GoogleClient) throws {
    guard try client() != new else { return }
    try store.delete("refreshToken")
    access = nil
    try store.save(JSONEncoder().encode(new), as: "client")
  }

  func connect(open: @Sendable (URL) async -> Bool) async throws {
    guard let client = try client() else { throw MediaFailure("Add the file from Google first.") }
    let request = try SignInRequest()
    let receiver = try SignInReceiver(request)
    defer { receiver.close() }
    let redirect = try await receiver.start()
    guard await open(request.page(client: client, redirect: redirect)) else {
      throw MediaFailure("Could not open the browser.")
    }
    let code = try await receiver.code()
    let answer = try await token(client, [
      "grant_type": "authorization_code", "code": code,
      "code_verifier": request.verifier, "redirect_uri": redirect,
    ])
    // Google lets the user allow only a part. Without a list, everything was allowed.
    let allowed = (answer.scope ?? SignInRequest.scope).split(separator: " ").map(String.init)
    guard allowed.contains(SignInRequest.upload) else {
      throw MediaFailure("RECedit may not upload yet. Connect again and allow it to manage your YouTube videos.")
    }
    guard let refresh = answer.refresh_token else { throw MediaFailure("Google gave no lasting access. Connect again.") }
    for mark in ["canRead", "canEdit"] { try store.delete(mark) }
    try store.save(Data(refresh.utf8), as: "refreshToken")
    let canEdit = allowed.contains(SignInRequest.edit)
    if canEdit { try store.save(Data("yes".utf8), as: "canEdit") }
    if canEdit || allowed.contains(SignInRequest.read) { try store.save(Data("yes".utf8), as: "canRead") }
    keep(answer)
  }

  /// Forgets the connection here, also when Google cannot be reached to end it there.
  func disconnect() async throws {
    let refresh = try store.read("refreshToken")
    try store.delete("refreshToken")
    access = nil
    guard let refresh else { return }
    let request = form("https://oauth2.googleapis.com/revoke", ["token": String(decoding: refresh, as: UTF8.self)])
    let status = (try? await session.data(for: request).1 as? HTTPURLResponse)?.statusCode
    // 400: Google had already ended it.
    guard status == 200 || status == 400 else {
      throw MediaFailure("Disconnected on this Mac, but Google could not be reached. Remove RECedit at myaccount.google.com/connections too.")
    }
  }

  func accessToken() async throws -> String {
    if let access, access.expires > Date() { return access.token }
    guard let client = try client(), let refresh = try store.read("refreshToken") else {
      throw MediaFailure("Connect YouTube first.")
    }
    let answer = try await token(client, [
      "grant_type": "refresh_token", "refresh_token": String(decoding: refresh, as: UTF8.self),
    ])
    keep(answer)
    return answer.access_token
  }

  private struct Answer: Decodable {
    let access_token: String
    let expires_in: Double
    let refresh_token: String?
    let scope: String?
  }

  /// Renews a minute early, so a token does not end on its way.
  private func keep(_ answer: Answer) {
    access = (answer.access_token, Date().addingTimeInterval(answer.expires_in - 60))
  }

  private func token(_ client: GoogleClient, _ fields: [String: String]) async throws -> Answer {
    var all = fields
    all["client_id"] = client.id
    all["client_secret"] = client.secret
    let (data, response) = try await session.data(for: form("https://oauth2.googleapis.com/token", all))
    if (response as? HTTPURLResponse)?.statusCode == 200 { return try JSONDecoder().decode(Answer.self, from: data) }
    struct Problem: Decodable { let error: String }
    switch (try? JSONDecoder().decode(Problem.self, from: data))?.error {
    case "invalid_grant":
      if fields["grant_type"] == "refresh_token" { try store.delete("refreshToken") }
      throw MediaFailure("Google ended the connection. Connect YouTube again.")
    case "invalid_client", "unauthorized_client":
      throw MediaFailure("Google does not accept this client file any more. Create a new Desktop app client and choose its file.")
    case let problem:
      throw MediaFailure("Google did not answer the sign-in as expected (\(problem ?? "no reason given")). Try again.")
    }
  }

  private func form(_ address: String, _ fields: [String: String]) -> URLRequest {
    let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    var request = URLRequest(url: URL(string: address)!)
    request.httpMethod = "POST"
    request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    request.httpBody = Data(fields.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: safe)!)" }
      .joined(separator: "&").utf8)
    return request
  }
}

/// The addresses used here answer directly. Following a redirect could hand a token to another host.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
  func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                  newRequest request: URLRequest) async -> URLRequest? { nil }
}

extension URLSession {
  /// Keeps no cookies, cache or credentials on disk.
  static let publishing = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
}
