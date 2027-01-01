import Foundation

/// The user's own app at Meta.
struct MetaApp: Codable, Equatable {
  let id: String
  let secret: String

  init(id: String, secret: String) throws {
    let id = id.trimmingCharacters(in: .whitespacesAndNewlines)
    let secret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
    guard (5...25).contains(id.count), id.allSatisfy({ $0.isASCII && $0.isNumber }) else {
      throw MediaFailure("The App ID has only digits. Copy it from Settings → Basic in your Meta app.")
    }
    guard (16...128).contains(secret.count), secret.allSatisfy({ $0.isHexDigit }) else {
      throw MediaFailure("This is not an App secret. In Settings → Basic press Show, then copy the whole secret.")
    }
    (self.id, self.secret) = (id, secret)
  }
}

/// Everything RECedit asks Meta. Only fixed addresses, and tokens only in headers.
enum MetaGraph {
  static let version = "v27.0"
  static let host = "https://graph.facebook.com/\(version)"

  static func request(_ path: String, _ fields: [String: String] = [:], token: String? = nil,
                      method: String = "GET") -> URLRequest {
    let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    let form = fields.sorted { $0.key < $1.key }
      .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: safe)!)" }.joined(separator: "&")
    let inAddress = method == "GET" && !form.isEmpty
    var request = URLRequest(url: URL(string: "\(host)/\(path)\(inAddress ? "?\(form)" : "")")!)
    request.httpMethod = method
    if method == "POST" {
      request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
      request.httpBody = Data(form.utf8)
    }
    if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
    return request
  }

  static func read<Answer: Decodable>(_ type: Answer.Type, _ request: URLRequest, _ session: URLSession) async throws -> Answer {
    let (data, response) = try await session.data(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard status == 200 else { throw problem(data, status) }
    guard let answer = try? JSONDecoder().decode(type, from: data) else {
      throw MediaFailure("Instagram answered in a way RECedit does not understand.")
    }
    return answer
  }

  struct Problem: Error {
    let failure: MediaFailure
    var temporary = false
    /// Meta no longer accepts the token.
    var signedOut = false
    /// The video was sent, but is not ready to be published.
    var notReady = false
  }

  static func problem(_ data: Data, _ status: Int) -> Problem {
    struct Answer: Decodable {
      struct Detail: Decodable {
        let message: String?
        let code: Int?
        let error_subcode: Int?
        let is_transient: Bool?
        let error_user_msg: String?
      }
      let error: Detail
    }
    let detail = (try? JSONDecoder().decode(Answer.self, from: data))?.error
    func fail(_ text: String) -> Problem { Problem(failure: MediaFailure(text)) }
    switch (detail?.code, detail?.error_subcode) {
    case (190, _):
      return Problem(failure: MediaFailure("Meta ended the connection. Connect Instagram again in Settings."), signedOut: true)
    case (100, 36009):
      return fail("Facebook had already used this sign-in. Press Connect Instagram again.")
    case (9007, _), (_, 2207027):
      return Problem(failure: MediaFailure("Instagram is still preparing the video."), notReady: true)
    case (_, 2207042):
      return fail("This account has reached Instagram's limit of posts for today. Try again tomorrow.")
    case (_, 2207050):
      return fail("Instagram has restricted this account. Open the Instagram app and follow what it asks.")
    case (_, 2207051):
      return fail("Instagram stopped this post as possible spam. Try again later.")
    case (_, 2207026):
      return fail("Instagram does not accept this video format.")
    case (10, _), (.some(200...299), _):
      return fail("RECedit may not do this yet. Connect Instagram again and allow everything it asks for. (\(detail?.message ?? "no permission"))")
    default: break
    }
    if status >= 500 || status == 429 || detail?.is_transient == true || [4, 17, 32, 613].contains(detail?.code ?? 0) {
      return Problem(failure: MediaFailure("Instagram is busy. Try again in some minutes."), temporary: true)
    }
    return fail("Instagram refused: \(detail?.error_user_msg ?? detail?.message ?? "error \(status)")")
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

/// An Instagram account with its Page. The Page's token can do nothing outside what the user allowed.
struct InstagramLogin: Codable, Equatable {
  let id: String
  let username: String
  let page: String
  let token: String
}

/// Keeps the connection to one Instagram account.
actor InstagramConnection {
  static let scopes = ["instagram_basic", "instagram_content_publish", "pages_show_list", "pages_read_engagement"]
  private let store: SecretStore
  private let session: URLSession
  private let defaults: UserDefaults
  private static let nameKey = "instagramUsername"

  init(store: SecretStore = KeychainStore(service: "RECedit.Instagram"), session: URLSession = .publishing,
       defaults: UserDefaults = .standard) {
    (self.store, self.session, self.defaults) = (store, session, defaults)
  }

  private func app() throws -> MetaApp? {
    try store.read("app").flatMap { try? JSONDecoder().decode(MetaApp.self, from: $0) }
  }

  /// Opens no secret, so macOS never asks for a password here. The name is public and kept outside the Keychain.
  func status() throws -> (hasApp: Bool, connected: Bool, username: String?) {
    let hasApp = try store.has("app")
    let connected = try hasApp && store.has("login")
    return (hasApp, connected, connected ? defaults.string(forKey: Self.nameKey) : nil)
  }

  /// A connection belongs to the app it was made with, so another app ends it.
  func use(_ new: MetaApp) throws {
    guard try app() != new else { return }
    try forget()
    try store.save(JSONEncoder().encode(new), as: "app")
  }

  private func forget() throws {
    try store.delete("login")
    try store.delete("userToken")
    defaults.removeObject(forKey: Self.nameKey)
  }

  static func page(app: MetaApp, redirect: String, state: String) -> URL {
    var parts = URLComponents(string: "https://www.facebook.com/\(MetaGraph.version)/dialog/oauth")!
    parts.queryItems = [
      "client_id": app.id, "redirect_uri": redirect, "state": state, "response_type": "code",
      "scope": scopes.joined(separator: ","), "auth_type": "rerequest",
    ].map { URLQueryItem(name: $0.key, value: $0.value) }
    return parts.url!
  }

  func connect(open: @Sendable (URL) async -> Bool,
               choose: @Sendable ([InstagramLogin]) async -> InstagramLogin?) async throws {
    guard let app = try app() else { throw MediaFailure("Add your Meta app first.") }
    do {
      let request = try SignInRequest(service: "Facebook")
      let receiver = try SignInReceiver(request)
      defer { receiver.close() }
      // Meta allows an address without HTTPS only when it is written as localhost.
      let redirect = try await receiver.start().replacingOccurrences(of: "127.0.0.1", with: "localhost") + "/"
      guard await open(Self.page(app: app, redirect: redirect, state: request.state)) else {
        throw MediaFailure("Could not open the browser.")
      }
      let code = try await receiver.code()
      let secrets = ["client_id": app.id, "client_secret": app.secret]
      let short = try await token(secrets.merging(["code": code, "redirect_uri": redirect]) { _, new in new })
      // A Page token made from a long token has no end date.
      let long = try await token(secrets.merging(
        ["grant_type": "fb_exchange_token", "fb_exchange_token": short]) { _, new in new })
      try await checkPermissions(long)
      let pages = try await pages(long, app)
      let found = pages.compactMap(\.login)
      guard !found.isEmpty else {
        guard let page = pages.first else {
          throw MediaFailure("Facebook showed RECedit no Page. Connect again, press Edit settings in the browser, and choose your Page and your Instagram account.")
        }
        throw MediaFailure("The Page “\(page.name)” was found, but not its Instagram account. Connect again, press Edit settings in the browser, and choose the Instagram account too.")
      }
      guard let login = found.count == 1 ? found[0] : await choose(found) else { throw CancellationError() }
      try Task.checkCancellation()
      try store.save(Data(long.utf8), as: "userToken")
      try store.save(JSONEncoder().encode(login), as: "login")
      defaults.set(login.username, forKey: Self.nameKey)
    } catch { throw MetaGraph.readable(error) }
  }

  private func token(_ fields: [String: String]) async throws -> String {
    struct Answer: Decodable { let access_token: String }
    // macOS may send a GET twice when a connection breaks, and Facebook accepts a code only once.
    return try await MetaGraph.read(Answer.self,
      MetaGraph.request("oauth/access_token", fields, method: "POST"), session).access_token
  }

  private func checkPermissions(_ token: String) async throws {
    struct Answer: Decodable {
      struct Item: Decodable { let permission: String; let status: String }
      let data: [Item]
    }
    let items = try await MetaGraph.read(Answer.self, MetaGraph.request("me/permissions", token: token), session).data
    let granted = Set(items.filter { $0.status == "granted" }.map(\.permission))
    guard granted.isSuperset(of: Self.scopes) else {
      throw MediaFailure("Something was not allowed, so RECedit cannot publish. Connect again and allow everything.")
    }
  }

  private struct Page: Decodable {
    struct Account: Decodable { let id: String; let username: String? }
    static let fields = "name,access_token,instagram_business_account{id,username}"
    let name: String
    let access_token: String?
    let instagram_business_account: Account?

    var login: InstagramLogin? {
      guard let account = instagram_business_account, let access_token, InstagramPublisher.isId(account.id) else { return nil }
      return InstagramLogin(id: account.id, username: account.username ?? name, page: name, token: access_token)
    }
  }

  private func pages(_ token: String, _ app: MetaApp) async throws -> [Page] {
    struct Listed: Decodable { let data: [Page] }
    let listed = try await MetaGraph.read(Listed.self,
      MetaGraph.request("me/accounts", ["fields": Page.fields, "limit": "100"], token: token), session).data
    if listed.contains(where: { $0.login != nil }) { return listed }
    // The list can miss Pages of a business portfolio. The token itself knows which Pages the user chose.
    struct Details: Decodable {
      struct Inner: Decodable {
        struct Scope: Decodable { let scope: String; let target_ids: [String]? }
        let granular_scopes: [Scope]?
      }
      let data: Inner
    }
    let details = try? await MetaGraph.read(Details.self,
      MetaGraph.request("debug_token", ["input_token": token], token: "\(app.id)|\(app.secret)"), session)
    let chosen = Set((details?.data.granular_scopes ?? []).filter { $0.scope.hasPrefix("pages_") }.flatMap { $0.target_ids ?? [] })
    var found: [Page] = []
    for id in chosen.sorted().prefix(20) where InstagramPublisher.isId(id) {
      if let page = try? await MetaGraph.read(Page.self,
        MetaGraph.request(id, ["fields": Page.fields], token: token), session) { found.append(page) }
    }
    return found.isEmpty ? listed : found
  }

  func login() throws -> InstagramLogin {
    guard let data = try store.read("login"), let login = try? JSONDecoder().decode(InstagramLogin.self, from: data) else {
      throw MediaFailure("Connect Instagram first.")
    }
    return login
  }

  /// Meta ended it. The app stays, so connecting again is one press.
  func ended() { try? forget() }

  /// Forgets the connection here, also when Meta cannot be reached to end it there.
  func disconnect() async throws {
    let token = try store.read("userToken").map { String(decoding: $0, as: UTF8.self) }
    try forget()
    guard let token else { return }
    struct Answer: Decodable { let success: Bool }
    let answer = try? await MetaGraph.read(Answer.self,
      MetaGraph.request("me/permissions", token: token, method: "DELETE"), session)
    guard answer?.success == true else {
      throw MediaFailure("Disconnected on this Mac, but Meta did not confirm it. Remove your app on Facebook too: Settings → Business integrations.")
    }
  }
}
