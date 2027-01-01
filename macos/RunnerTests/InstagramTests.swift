import AVFoundation
import Foundation
import Testing
@testable import RECedit

struct InstagramTests {
  private let app = try! MetaApp(id: "123456789", secret: String(repeating: "a1", count: 16))
  private let login = InstagramLogin(id: "178", username: "creator", page: "My Page", token: "page-token")

  private func message(_ work: () async throws -> Void) async -> String? {
    do { try await work(); return nil } catch { return (error as? MediaFailure)?.description ?? "\(error)" }
  }

  private func query(_ url: URL) -> [String: String] {
    Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
  }

  private func movie(_ bytes: Int = 5000) throws -> (URL, Data) {
    let data = Data((0..<bytes).map { UInt8($0 % 251) })
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try data.write(to: url)
    return (url, data)
  }

  private func publisher(_ handler: @escaping FakeGoogle.Handler) -> InstagramPublisher {
    InstagramPublisher(login: login, session: FakeGoogle.session(handler), waits: [0, 0], checkEvery: 0, checks: 5)
  }

  private let container = (200, [String: String](), #"{"id":"900","uri":"https://rupload.facebook.com/ig-api-upload/v27.0/900"}"#)
  private func status(_ code: String) -> (Int, [String: String], String) { (200, [:], #"{"status_code":"\#(code)","status":"why","id":"900"}"#) }

  // MARK: - Sign-in

  @Test func checksTheAppBeforeSaving() {
    #expect(throws: MediaFailure.self) { try MetaApp(id: "my app", secret: app.secret) }
    #expect(throws: MediaFailure.self) { try MetaApp(id: app.id, secret: "password") }
    #expect(throws: Never.self) { try MetaApp(id: " 123456789\n", secret: " \(app.secret) ") }
  }

  private func connection(_ store: MemoryStore, calls: Log<FakeGoogle.Call>, denied: String? = nil,
                          pages: String? = nil, chosen: String? = nil) throws -> (InstagramConnection, UserDefaults) {
    let defaults = try #require(UserDefaults(suiteName: "RECedit.test.\(UUID().uuidString)"))
    let session = FakeGoogle.session { call in
      calls.add(call)
      switch (call.request.url!.path, call.request.httpMethod) {
      case ("/v27.0/oauth/access_token", _):
        // A GET could be sent twice, and a code works once.
        #expect(call.request.httpMethod == "POST" && call.request.url?.query == nil)
        let long = call.form["grant_type"] == "fb_exchange_token"
        return (200, [:], #"{"access_token":"\#(long ? "long" : "short")","token_type":"bearer"}"#)
      case ("/v27.0/me/permissions", "DELETE"): return (200, [:], #"{"success":true}"#)
      case ("/v27.0/me/permissions", _):
        let items = InstagramConnection.scopes.map { #"{"permission":"\#($0)","status":"\#($0 == denied ? "declined" : "granted")"}"# }
        return (200, [:], #"{"data":[\#(items.joined(separator: ","))]}"#)
      case ("/v27.0/me/accounts", _):
        return (200, [:], pages ?? #"{"data":[{"name":"Empty","access_token":"x"},{"name":"My Page","access_token":"page-token","instagram_business_account":{"id":"178","username":"creator"}}]}"#)
      case ("/v27.0/debug_token", _) where chosen != nil:
        return (200, [:], #"{"data":{"granular_scopes":[{"scope":"instagram_basic","target_ids":["178"]},{"scope":"pages_show_list","target_ids":["42"]}]}}"#)
      case ("/v27.0/42", _): return (200, [:], chosen ?? "{}")
      default: return (404, [:], "{}")
      }
    }
    return (InstagramConnection(store: store, session: session, defaults: defaults), defaults)
  }

  @Sendable private func allow(_ url: URL) async -> Bool {
    let fields = query(url)
    let back = URL(string: "\(fields["redirect_uri"]!)?code=good&state=\(fields["state"]!)")!
    let answer = try? await URLSession.shared.data(from: back)
    return (answer?.1 as? HTTPURLResponse)?.statusCode == 200
  }

  @Test func signsInAndKeepsThePageToken() async throws {
    let store = MemoryStore(), calls = Log<FakeGoogle.Call>(), opened = Log<URL>()
    let (instagram, _) = try connection(store, calls: calls)
    try await instagram.use(app)
    try await instagram.connect(open: { opened.add($0); return await allow($0) }, choose: { _ in nil })

    let page = try #require(opened.all.first)
    #expect(page.host == "www.facebook.com")
    let asked = query(page)
    #expect(asked["redirect_uri"]?.hasPrefix("http://localhost:") == true)
    #expect(asked["scope"] == InstagramConnection.scopes.joined(separator: ","))
    #expect(!page.absoluteString.contains(app.secret))
    // The address must be the same in both steps.
    #expect(calls.all[0].form["redirect_uri"] == asked["redirect_uri"])
    #expect(calls.all.last?.header("Authorization") == "Bearer long")
    #expect(calls.all.allSatisfy { $0.request.url?.host == "graph.facebook.com" })

    #expect(try await instagram.login() == login)
    let status = try await instagram.status()
    #expect(status.connected && status.username == "creator")

    try await instagram.disconnect()
    #expect(calls.all.last?.request.httpMethod == "DELETE")
    #expect(store.read("login") == nil && store.read("userToken") == nil && store.read("app") != nil)
  }

  @Test func explainsAnIncompleteSignIn() async throws {
    let store = MemoryStore()
    let (partly, _) = try connection(store, calls: Log(), denied: "instagram_content_publish")
    try await partly.use(app)
    #expect(await message { try await partly.connect(open: allow, choose: { _ in nil }) }?.contains("allow everything") == true)
    let (empty, _) = try connection(store, calls: Log(), pages: #"{"data":[]}"#)
    #expect(await message { try await empty.connect(open: allow, choose: { _ in nil }) }?.contains("showed RECedit no Page") == true)
    let (bare, _) = try connection(store, calls: Log(), pages: #"{"data":[{"name":"My Page","access_token":"x"}]}"#)
    #expect(await message { try await bare.connect(open: allow, choose: { _ in nil }) }?.contains("“My Page” was found") == true)
    #expect(store.read("login") == nil)
  }

  @Test func findsAPageThatFacebookLeavesOutOfTheList() async throws {
    let (instagram, _) = try connection(MemoryStore(), calls: Log(), pages: #"{"data":[]}"#,
      chosen: #"{"id":"42","name":"My Page","access_token":"page-token","instagram_business_account":{"id":"178","username":"creator"}}"#)
    try await instagram.use(app)
    try await instagram.connect(open: allow, choose: { _ in nil })
    #expect(try await instagram.login() == login)
  }

  @Test func asksWhichAccount() async throws {
    let store = MemoryStore()
    let two = #"{"data":[{"name":"A","access_token":"a","instagram_business_account":{"id":"1","username":"one"}},{"name":"B","access_token":"b","instagram_business_account":{"id":"2","username":"two"}}]}"#
    let (instagram, _) = try connection(store, calls: Log(), pages: two)
    try await instagram.use(app)
    try await instagram.connect(open: allow, choose: { $0.last })
    #expect(try await instagram.login().username == "two")
    // Another Meta app ends the connection.
    try await instagram.use(MetaApp(id: "987654321", secret: app.secret))
    #expect(try await instagram.status().connected == false)
  }

  // MARK: - Publishing

  @Test func sendsTheFileThenPublishes() async throws {
    let (url, data) = try movie()
    defer { try? FileManager.default.removeItem(at: url) }
    let calls = Log<FakeGoogle.Call>(), checks = Log<Int>()
    let sender = publisher { call in
      calls.add(call)
      switch call.request.url!.path {
      case "/v27.0/178/media": return container
      case "/ig-api-upload/v27.0/900": return (200, [:], #"{"success":true,"message":"Upload successful."}"#)
      case "/v27.0/900": return status(checks.add(1) < 3 ? "IN_PROGRESS" : "FINISHED")
      case "/v27.0/178/media_publish": return (200, [:], #"{"id":"555"}"#)
      case "/v27.0/555": return (200, [:], #"{"permalink":"https://www.instagram.com/reel/ABCdef123/","id":"555"}"#)
      default: return (404, [:], "{}")
      }
    }
    let id = try await sender.publish(url, caption: "Hello & #flutter\nनमस्ते", coverMs: 1500) { _, _ in }
    #expect(id == "555")
    #expect(await sender.link("555") == "https://www.instagram.com/reel/ABCdef123/")
    let made = calls.all[0]
    #expect(made.form == ["media_type": "REELS", "upload_type": "resumable", "caption": "Hello & #flutter\nनमस्ते", "thumb_offset": "1500"])
    #expect(made.header("Authorization") == "Bearer page-token")
    let sent = calls.all[1]
    #expect(sent.request.url?.host == "rupload.facebook.com")
    #expect(sent.body == data)
    #expect(sent.header("Authorization") == "OAuth page-token")
    #expect(sent.header("offset") == "0" && sent.header("file_size") == "5000")
    #expect(calls.all.first { $0.request.url!.path.hasSuffix("media_publish") }?.form == ["creation_id": "900"])
  }

  @Test func startsAgainAfterABrokenUpload() async throws {
    let (url, _) = try movie()
    defer { try? FileManager.default.removeItem(at: url) }
    let uploads = Log<Int>(), containers = Log<Int>(), published = Log<Int>()
    let id = try await publisher { call in
      let path = call.request.url!.path
      if path.hasSuffix("/media") { containers.add(1); return container }
      if path.hasPrefix("/ig-api") { return uploads.add(1) == 1 ? nil : (200, [:], #"{"success":true}"#) }
      if path.hasSuffix("/media_publish") { published.add(1); return (200, [:], #"{"id":"555"}"#) }
      return status("FINISHED")
    }.publish(url, caption: "", coverMs: 0) { _, _ in }
    #expect(id == "555")
    #expect(containers.all.count == 2 && uploads.all.count == 2 && published.all.count == 1)
  }

  @Test func doesNotPublishTwiceWhenTheAnswerIsLost() async throws {
    let (url, _) = try movie()
    defer { try? FileManager.default.removeItem(at: url) }
    for public_ in [true, false] {
      let published = Log<Int>()
      let sender = publisher { call in
        let path = call.request.url!.path
        if path.hasSuffix("/media") { return container }
        if path.hasPrefix("/ig-api") { return (200, [:], #"{"success":true}"#) }
        if path.hasSuffix("/media_publish") { return published.add(1) == 1 ? nil : (200, [:], #"{"id":"555"}"#) }
        return status(public_ && !published.all.isEmpty ? "PUBLISHED" : "FINISHED")
      }
      let id = try await sender.publish(url, caption: "", coverMs: 0) { _, _ in }
      #expect(id == (public_ ? nil : "555"))
      #expect(published.all.count == (public_ ? 1 : 2))
    }
  }

  @Test func cancellingBeforePublishingPublishesNothing() async throws {
    let (url, _) = try movie()
    defer { try? FileManager.default.removeItem(at: url) }
    let published = Log<Int>()
    var sender = publisher { call in
      let path = call.request.url!.path
      if path.hasSuffix("/media") { return container }
      if path.hasPrefix("/ig-api") { return (200, [:], #"{"success":true}"#) }
      if path.hasSuffix("/media_publish") { published.add(1) }
      return status("IN_PROGRESS")
    }
    sender.checkEvery = 30
    let (steps, tell) = AsyncStream<Bool>.makeStream()
    let task = Task { [sender] in
      try await sender.publish(url, caption: "", coverMs: 0) { step, _ in if step == .processing { tell.yield(true) } }
    }
    for await _ in steps { break }
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(published.all.isEmpty)
  }

  @Test func explainsProblems() async throws {
    let (url, _) = try movie()
    defer { try? FileManager.default.removeItem(at: url) }
    func result(_ answer: @escaping FakeGoogle.Handler) async -> String? {
      await message { _ = try await publisher(answer).publish(url, caption: "", coverMs: 0) { _, _ in } }
    }
    let limit = await result { _ in (400, [:], #"{"error":{"message":"x","code":9,"error_subcode":2207042}}"#) }
    #expect(limit?.contains("limit of posts") == true)
    let elsewhere = await result { _ in (200, [:], #"{"id":"900","uri":"https://rupload.facebook.com.evil.example/900"}"#) }
    #expect(elsewhere?.contains("no address") == true)
    let broken = await result { call in
      let path = call.request.url!.path
      if path.hasSuffix("/media") { return container }
      if path.hasPrefix("/ig-api") { return (200, [:], #"{"success":true}"#) }
      return status("ERROR")
    }
    #expect(broken?.contains("could not use the video: why") == true)
    let offline = await result { _ in nil }
    #expect(offline != nil && offline?.contains("http") == false)
    await #expect(throws: InstagramPublisher.SignedOut.self) {
      _ = try await publisher { _ in (400, [:], #"{"error":{"message":"x","code":190}}"#) }
        .publish(url, caption: "", coverMs: 0) { _, _ in }
    }
  }

  @Test func acceptsOnlyLinksToPosts() {
    #expect(InstagramPublisher.postURL("https://www.instagram.com/reel/ABCdef123/?igsh=x") == "https://www.instagram.com/reel/ABCdef123/")
    #expect(InstagramPublisher.postURL("https://instagram.com/creator/reels/ABCdef123") == "https://www.instagram.com/reel/ABCdef123/")
    #expect(InstagramPublisher.postURL("https://www.instagram.com/p/ABCdef123/") == "https://www.instagram.com/p/ABCdef123/")
    for bad in ["", "http://www.instagram.com/reel/ABCdef123/", "https://instagram.com.evil.example/reel/ABCdef123/", "https://www.instagram.com/creator/", "https://a@www.instagram.com/reel/ABCdef123/"] {
      #expect(InstagramPublisher.postURL(bad) == nil)
    }
  }
}
