import Foundation

/// The user's own app at LinkedIn.
struct LinkedInApp: Codable, Equatable {
  let id: String
  let secret: String

  init(id: String, secret: String) throws {
    let id = id.trimmingCharacters(in: .whitespacesAndNewlines)
    let secret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
    guard (8...60).contains(id.count), id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
      throw MediaFailure("This is not a Client ID. It has only letters and digits. Copy it from the Auth page of your LinkedIn app.")
    }
    guard (12...300).contains(secret.count), secret != id, secret.utf8.allSatisfy({ (33...126).contains($0) }) else {
      throw MediaFailure("This is not a Client Secret. On the Auth page of your LinkedIn app show it, then copy all of it.")
    }
    (self.id, self.secret) = (id, secret)
  }
}

/// Everything RECedit asks LinkedIn. Only fixed addresses, and tokens only in headers.
enum LinkedInAPI {
  /// LinkedIn keeps each version for at least a year, so this needs a new one from time to time.
  static let version = "202611"
  static let host = "https://api.linkedin.com"

  static func request(_ path: String, _ body: Data? = nil, token: String) -> URLRequest {
    var request = URLRequest(url: URL(string: "\(host)/\(path)")!)
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    request.setValue(version, forHTTPHeaderField: "Linkedin-Version")
    request.setValue("2.0.0", forHTTPHeaderField: "X-Restli-Protocol-Version")
    if let body {
      request.httpMethod = "POST"
      request.httpBody = body
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    return request
  }

  /// LinkedIn writes the same names with %3A, never with colons.
  static func encoded(_ urn: String) -> String { urn.replacingOccurrences(of: ":", with: "%3A") }

  static func answer(_ request: URLRequest, _ session: URLSession) async throws -> (Data, HTTPURLResponse) {
    let (data, response) = try await session.data(for: request)
    guard let response = response as? HTTPURLResponse, (200...299).contains(response.statusCode) else {
      throw problem(data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
    return (data, response)
  }

  static func read<Answer: Decodable>(_ type: Answer.Type, _ request: URLRequest, _ session: URLSession) async throws -> Answer {
    let data = try await answer(request, session).0
    guard let answer = try? JSONDecoder().decode(type, from: data) else {
      throw MediaFailure("LinkedIn answered in a way RECedit does not understand.")
    }
    return answer
  }

  struct Problem: Error {
    let failure: MediaFailure
    let status: Int
    /// LinkedIn did nothing with the request, so it can be sent again.
    var temporary = false
    /// LinkedIn no longer accepts the token.
    var signedOut = false
  }

  static func problem(_ data: Data, _ status: Int) -> Problem {
    struct Answer: Decodable {
      let message: String?
      let code: String?
      let error: String?
      let error_description: String?
    }
    let detail = try? JSONDecoder().decode(Answer.self, from: data)
    func fail(_ text: String, temporary: Bool = false) -> Problem {
      Problem(failure: MediaFailure(text), status: status, temporary: temporary)
    }
    let reason = String((detail?.message ?? detail?.error_description ?? "error \(status)").prefix(300))
    if detail?.error == "invalid_client" || reason.contains("Client authentication failed") {
      return fail("LinkedIn does not accept this Client ID and Client Secret. Press Change LinkedIn app… and paste both again.")
    }
    if detail?.code == "NONEXISTENT_VERSION" || status == 426 {
      return fail("LinkedIn no longer accepts the way this version of RECedit asks. Update RECedit.")
    }
    switch status {
    case 401:
      return Problem(failure: MediaFailure("LinkedIn ended the connection. Connect LinkedIn again in Settings."),
        status: status, signedOut: true)
    case 403:
      return fail("LinkedIn did not allow this. Look whether your LinkedIn app has the product Share on LinkedIn, then connect again. (\(reason))")
    case 429: return fail("LinkedIn has had enough requests for now. Try again later, at the latest tomorrow.", temporary: true)
    case 500...: return fail("LinkedIn is busy. Try again in some minutes.", temporary: true)
    default: return fail("LinkedIn refused: \(reason)")
    }
  }

  /// In words for the user. A network error may hold the address, so only its description is kept.
  static func readable(_ error: Error) -> Error {
    switch error {
    case is CancellationError: return error
    case let error as URLError:
      return error.code == .cancelled ? CancellationError() : MediaFailure(error.localizedDescription)
    case let error as Problem: return error.failure
    default: return error
    }
  }
}

struct LinkedInLogin: Codable, Equatable {
  /// The person's id for this app only.
  let id: String
  let name: String
  let token: String
  let expiresMs: Int64

  static func isId(_ text: String) -> Bool {
    (1...80).contains(text.count) && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
  }
}

/// Keeps the connection to one LinkedIn profile.
actor LinkedInConnection {
  static let scopes = ["openid", "profile", "w_member_social"]
  /// The address must stand in the user's LinkedIn app, so its port is always the same.
  static let port: UInt16 = 47811
  private let store: SecretStore
  private let session: URLSession
  private let defaults: UserDefaults
  private let port: UInt16
  private static let nameKey = "linkedInName", expiresKey = "linkedInExpiresMs"

  init(store: SecretStore = KeychainStore(service: "RECedit.LinkedIn"), session: URLSession = .publishing,
       defaults: UserDefaults = .standard, port: UInt16 = LinkedInConnection.port) {
    (self.store, self.session, self.defaults, self.port) = (store, session, defaults, port)
  }

  private func app() throws -> LinkedInApp? {
    try store.read("app").flatMap { try? JSONDecoder().decode(LinkedInApp.self, from: $0) }
  }

  private static var nowMs: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

  /// Opens no secret, so macOS never asks for a password here. Name and end are kept outside the Keychain.
  /// After the end there is an `expiresMs`, but no connection.
  func status() throws -> (hasApp: Bool, connected: Bool, name: String?, expiresMs: Int64?) {
    let hasApp = try store.has("app")
    guard try hasApp && store.has("login") else { return (hasApp, false, nil, nil) }
    let expires = (defaults.object(forKey: Self.expiresKey) as? NSNumber)?.int64Value
    return (hasApp, expires.map { $0 > Self.nowMs } ?? true, defaults.string(forKey: Self.nameKey), expires)
  }

  /// A connection belongs to the app it was made with, so another app ends it.
  func use(_ new: LinkedInApp) throws {
    guard try app() != new else { return }
    try disconnect()
    try store.save(JSONEncoder().encode(new), as: "app")
  }

  /// Forgets the connection on this Mac. LinkedIn's documentation has no way to end it there.
  func disconnect() throws {
    try store.delete("login")
    for key in [Self.nameKey, Self.expiresKey] { defaults.removeObject(forKey: key) }
  }

  static func page(app: LinkedInApp, redirect: String, state: String) -> URL {
    var parts = URLComponents(string: "https://www.linkedin.com/oauth/v2/authorization")!
    parts.queryItems = [
      "response_type": "code", "client_id": app.id, "redirect_uri": redirect, "state": state,
      "scope": scopes.joined(separator: " "),
    ].map { URLQueryItem(name: $0.key, value: $0.value) }
    return parts.url!
  }

  func connect(open: @Sendable (URL) async -> Bool) async throws {
    guard let app = try app() else { throw MediaFailure("Add your LinkedIn app first.") }
    do {
      let request = try SignInRequest(service: "LinkedIn")
      let receiver = try SignInReceiver(request, port: port)
      defer { receiver.close() }
      do { _ = try await receiver.start() } catch let error where !(error is CancellationError) {
        throw MediaFailure("Another program uses the address http://localhost:\(port)/. Close it, or restart the Mac, and connect again.")
      }
      let redirect = "http://localhost:\(port)/"
      guard await open(Self.page(app: app, redirect: redirect, state: request.state)) else {
        throw MediaFailure("Could not open the browser.")
      }
      let code = try await receiver.code()
      let answer = try await token(app, code, redirect)
      let allowed = answer.scope?.split { $0 == "," || $0 == " " }.map(String.init) ?? Self.scopes
      guard allowed.contains("w_member_social") else {
        throw MediaFailure("LinkedIn did not allow posting. Add the product Share on LinkedIn to your LinkedIn app, then connect again.")
      }
      struct Person: Decodable { let sub: String; let name: String? }
      let person = try await LinkedInAPI.read(Person.self, LinkedInAPI.request("v2/userinfo", token: answer.access_token), session)
      guard LinkedInLogin.isId(person.sub) else { throw MediaFailure("LinkedIn did not say whose profile this is.") }
      try Task.checkCancellation()
      let login = LinkedInLogin(id: person.sub, name: person.name ?? "LinkedIn", token: answer.access_token,
        expiresMs: Self.nowMs + Int64(answer.expires_in * 1000))
      try store.save(JSONEncoder().encode(login), as: "login")
      defaults.set(login.name, forKey: Self.nameKey)
      defaults.set(NSNumber(value: login.expiresMs), forKey: Self.expiresKey)
    } catch { throw LinkedInAPI.readable(error) }
  }

  private struct Token: Decodable { let access_token: String; let expires_in: Double; let scope: String? }

  private func token(_ app: LinkedInApp, _ code: String, _ redirect: String) async throws -> Token {
    let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    let fields = ["grant_type": "authorization_code", "code": code, "redirect_uri": redirect,
                  "client_id": app.id, "client_secret": app.secret]
    var request = URLRequest(url: URL(string: "https://www.linkedin.com/oauth/v2/accessToken")!)
    request.httpMethod = "POST"
    request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    request.httpBody = Data(fields.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: safe)!)" }
      .joined(separator: "&").utf8)
    do { return try await LinkedInAPI.read(Token.self, request, session) } catch let error as LinkedInAPI.Problem where error.signedOut {
      // Here 401 is about the app, because there is no connection yet.
      throw MediaFailure("LinkedIn does not accept this Client ID and Client Secret. Press Change LinkedIn app… and paste both again.")
    }
  }

  func login() throws -> LinkedInLogin {
    guard let data = try store.read("login"), let login = try? JSONDecoder().decode(LinkedInLogin.self, from: data) else {
      throw MediaFailure("Connect LinkedIn first.")
    }
    guard login.expiresMs > Self.nowMs else {
      throw MediaFailure("LinkedIn ends every connection after about 60 days. Connect LinkedIn again in Settings.")
    }
    return login
  }

  /// LinkedIn ended it. The app stays, so connecting again is one press.
  func ended() { try? disconnect() }
}
