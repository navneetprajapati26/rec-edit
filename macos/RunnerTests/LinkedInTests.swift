import Foundation
import Testing
@testable import RECedit

struct LinkedInTests {
  private let app = try! LinkedInApp(id: "86abcdefgh12ij", secret: "WPL_AP1.example+secret/12==")
  private let login = LinkedInLogin(id: "782bbtaQ", name: "Jo Doe", token: "member-token", expiresMs: .max)
  private let video = "urn:li:video:C5505AQH-oV1qvnFtKA"

  private func message(_ work: () async throws -> Void) async -> String? {
    do { try await work(); return nil } catch { return (error as? MediaFailure)?.description ?? "\(error)" }
  }

  private func query(_ url: URL) -> [String: String] {
    Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
  }

  private func json(_ call: FakeGoogle.Call) -> NSDictionary {
    (try? JSONSerialization.jsonObject(with: call.body) as? NSDictionary) ?? [:]
  }

  // MARK: - Sign-in

  @Test func checksTheAppBeforeSaving() {
    #expect(throws: MediaFailure.self) { try LinkedInApp(id: "my app", secret: app.secret) }
    #expect(throws: MediaFailure.self) { try LinkedInApp(id: app.id, secret: "short") }
    #expect(throws: MediaFailure.self) { try LinkedInApp(id: app.id, secret: app.id) }
    #expect(throws: Never.self) { try LinkedInApp(id: " 86abcdefgh12ij\n", secret: " \(app.secret) ") }
  }

  /// Every test has a port of its own, because tests run at the same time.
  private func connection(_ store: MemoryStore, port: UInt16, calls: Log<FakeGoogle.Call> = Log(), scope: String = "openid,profile,w_member_social",
                          expires: Int = 5_184_000, token: (Int, String)? = nil) throws -> LinkedInConnection {
    let defaults = try #require(UserDefaults(suiteName: "RECedit.test.\(UUID().uuidString)"))
    let session = FakeGoogle.session { call in
      calls.add(call)
      switch call.request.url!.path {
      case "/oauth/v2/accessToken":
        if let token { return (token.0, [:], token.1) }
        return (200, [:], #"{"access_token":"member-token","expires_in":\#(expires),"scope":"\#(scope)"}"#)
      case "/v2/userinfo": return (200, [:], #"{"sub":"782bbtaQ","name":"Jo Doe"}"#)
      default: return (404, [:], "{}")
      }
    }
    return LinkedInConnection(store: store, session: session, defaults: defaults, port: port)
  }

  @Sendable private func allow(_ url: URL) async -> Bool {
    let fields = query(url)
    let back = URL(string: "\(fields["redirect_uri"]!)?code=good&state=\(fields["state"]!)")!
    let answer = try? await URLSession.shared.data(from: back)
    return (answer?.1 as? HTTPURLResponse)?.statusCode == 200
  }

  @Test func signsInTwiceAtTheSameAddress() async throws {
    let store = MemoryStore(), calls = Log<FakeGoogle.Call>(), opened = Log<URL>()
    let linkedIn = try connection(store, port: 47911, calls: calls)
    try await linkedIn.use(app)
    for _ in 0..<2 { try await linkedIn.connect { opened.add($0); return await allow($0) } }

    let page = try #require(opened.all.first)
    #expect(page.host == "www.linkedin.com" && page.path == "/oauth/v2/authorization")
    let asked = query(page)
    #expect(asked["redirect_uri"] == "http://localhost:47911/")
    #expect(asked["scope"] == "openid profile w_member_social")
    #expect(!page.absoluteString.contains(app.secret))
    #expect(query(opened.all[1])["state"] != asked["state"])
    let exchange = calls.all[0]
    #expect(exchange.request.httpMethod == "POST" && exchange.request.url?.host == "www.linkedin.com" && exchange.request.url?.query == nil)
    #expect(exchange.form == ["grant_type": "authorization_code", "code": "good", "redirect_uri": "http://localhost:47911/",
                              "client_id": app.id, "client_secret": app.secret])
    #expect(calls.all[1].header("Authorization") == "Bearer member-token")

    let saved = try await linkedIn.login()
    #expect(saved.id == "782bbtaQ" && saved.token == "member-token")
    let status = try await linkedIn.status()
    #expect(status.connected && status.name == "Jo Doe" && status.expiresMs == saved.expiresMs)
    try await linkedIn.disconnect()
    #expect(store.read("login") == nil && store.read("app") != nil)
  }

  @Test func theUsualAddressIsTheOneInTheGuide() { #expect(LinkedInConnection.port == 47811) }

  @Test func explainsAFailedSignIn() async throws {
    let store = MemoryStore()
    let noPosting = try connection(store, port: 47912, scope: "openid,profile")
    try await noPosting.use(app)
    #expect(await message { try await noPosting.connect(open: allow) }?.contains("Share on LinkedIn") == true)
    let wrongSecret = try connection(store, port: 47913, token: (401, #"{"error":"invalid_client","error_description":"Client authentication failed"}"#))
    #expect(await message { try await wrongSecret.connect(open: allow) }?.contains("does not accept this Client ID") == true)
    let refused = try connection(store, port: 47914)
    #expect(await message {
      try await refused.connect { url in
        let fields = query(url)
        _ = try? await URLSession.shared.data(from: URL(string: "\(fields["redirect_uri"]!)?error=user_cancelled_authorize&state=\(fields["state"]!)")!)
        return true
      }
    }?.contains("not allowed in the browser") == true)
    #expect(store.read("login") == nil)
  }

  @Test func saysWhenTheAddressIsTaken() async throws {
    let other = try SignInReceiver(SignInRequest(service: "Other"))
    defer { other.close() }
    let port = try #require(URL(string: try await other.start())?.port)
    let linkedIn = try connection(MemoryStore(), port: UInt16(port))
    try await linkedIn.use(app)
    #expect(await message { try await linkedIn.connect(open: allow) }?.contains("Another program uses") == true)
  }

  @Test func endsAfterItsTime() async throws {
    let linkedIn = try connection(MemoryStore(), port: 47915, expires: -1)
    try await linkedIn.use(app)
    try await linkedIn.connect(open: allow)
    let status = try await linkedIn.status()
    #expect(!status.connected && status.hasApp && status.expiresMs != nil)
    #expect(await message { _ = try await linkedIn.login() }?.contains("60 days") == true)
    // Another LinkedIn app forgets the old connection.
    try await linkedIn.use(LinkedInApp(id: "86zzzzzzzz12ij", secret: app.secret))
    #expect(try await linkedIn.status().expiresMs == nil)
  }

  // MARK: - Posting

  private func movie(_ bytes: Int = 200_000) throws -> (URL, Data) {
    let data = Data((0..<bytes).map { UInt8($0 % 251) })
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try data.write(to: url)
    return (url, data)
  }

  private func publisher(_ handler: @escaping FakeGoogle.Handler) -> LinkedInPublisher {
    LinkedInPublisher(login: login, session: FakeGoogle.session(handler), waits: [0, 0], checkEvery: 0, checks: 5)
  }

  private func place(_ host: String = "www.linkedin.com", thumbnail: Bool = false, parts: [(Int, Int)] = [(0, 119_999), (120_000, 239_999)]) -> (Int, [String: String], String) {
    let list = parts.enumerated().map { #"{"uploadUrl":"https://\#(host)/dms-uploads/part\#($0.offset)","firstByte":\#($0.element.0),"lastByte":\#($0.element.1)}"# }
    let picture = thumbnail ? #""thumbnailUploadUrl":"https://www.linkedin.com/dms-uploads/picture","# : ""
    return (200, [:], #"{"value":{"video":"\#(video)","uploadToken":"","uploadUrlsExpireAt":1,\#(picture)"uploadInstructions":[\#(list.joined(separator: ","))]}}"#)
  }

  /// A LinkedIn where everything works. [change] answers first.
  private func works(_ calls: Log<FakeGoogle.Call> = Log(), _ change: @escaping FakeGoogle.Handler = { _ in (0, [:], "") }) -> FakeGoogle.Handler {
    { call in
      calls.add(call)
      guard let own = change(call) else { return nil }
      if own.0 != 0 { return own }
      let url = call.request.url!
      switch (url.path, url.query) {
      case ("/rest/videos", "action=initializeUpload"):
        return place(thumbnail: String(decoding: call.body, as: UTF8.self).contains(#""uploadThumbnail":true"#))
      case ("/rest/videos", "action=finalizeUpload"): return (200, [:], "")
      case ("/rest/posts", _): return (201, ["x-restli-id": "urn:li:ugcPost:7123456789012345678"], "")
      case let (path, _) where path.hasPrefix("/dms-uploads/"): return (201, ["ETag": "\"\(path.suffix(5))\""], "")
      case let (path, _) where path.hasPrefix("/rest/videos/"): return (200, [:], #"{"status":"AVAILABLE"}"#)
      default: return (404, [:], "{}")
      }
    }
  }

  private let post = LinkedInPublisher.Post(title: "My title", text: "Hello (all) #flutter", connectionsOnly: false)
  private let link = "https://www.linkedin.com/feed/update/urn:li:ugcPost:7123456789012345678/"

  @Test func sendsThePartsThenPosts() async throws {
    let (url, data) = try movie()
    defer { try? FileManager.default.removeItem(at: url) }
    let calls = Log<FakeGoogle.Call>(), checks = Log<Int>()
    let sent = try await publisher(works(calls) { call in
      guard call.request.url!.path.hasPrefix("/rest/videos/") else { return (0, [:], "") }
      return (200, [:], #"{"status":"\#(checks.add(1) < 3 ? "PROCESSING" : "AVAILABLE")"}"#)
    }).publish(url, post, thumbnail: Data("picture".utf8)) { _, _ in }
    #expect(sent.url == link && sent.thumbnailProblem == nil)

    let all = calls.all
    #expect(all.map { $0.request.url!.lastPathComponent }
      == ["videos", "picture", "part0", "part1", "videos", video, video, video, "posts"])
    #expect(json(all[0]) == ["initializeUploadRequest": ["owner": "urn:li:person:782bbtaQ", "fileSizeBytes": data.count,
                                                        "uploadCaptions": false, "uploadThumbnail": true] as NSDictionary])
    #expect(all[1].header("media-type-family") == "STILLIMAGE" && all[1].body == Data("picture".utf8))
    #expect(all[2].body + all[3].body == data && all[2].body.count == 120_000)
    #expect(all[1...3].allSatisfy { $0.request.httpMethod == "PUT" && $0.header("Authorization") == nil })
    #expect(json(all[4]) == ["finalizeUploadRequest": ["video": video, "uploadToken": "", "uploadedPartIds": ["part0", "part1"]] as NSDictionary])
    #expect(all[5].request.url!.absoluteString.hasSuffix("/rest/videos/urn%3Ali%3Avideo%3AC5505AQH-oV1qvnFtKA"))
    for call in all where call.request.url!.host == "api.linkedin.com" {
      #expect(call.header("Authorization") == "Bearer member-token")
      #expect(call.header("Linkedin-Version") == LinkedInAPI.version && call.header("X-Restli-Protocol-Version") == "2.0.0")
    }
    let made = json(all[8])
    #expect(made["author"] as? String == "urn:li:person:782bbtaQ" && made["visibility"] as? String == "PUBLIC")
    #expect(made["lifecycleState"] as? String == "PUBLISHED")
    #expect(made["commentary"] as? String == ##"Hello \(all\) {hashtag|\#|flutter}"##)
    #expect((made["content"] as? NSDictionary)?["media"] as? NSDictionary == ["id": video, "title": "My title"])
  }

  @Test func sendsOnlyABrokenPartAgain() async throws {
    let (url, _) = try movie()
    defer { try? FileManager.default.removeItem(at: url) }
    let calls = Log<FakeGoogle.Call>(), breaks = Log<Int>()
    let sent = try await publisher(works(calls) { call in
      call.request.url!.path.hasSuffix("part1") && breaks.add(1) == 1 ? nil : (0, [:], "")
    }).publish(url, post, thumbnail: nil) { _, _ in }
    #expect(sent.url == link)
    #expect(calls.all.filter { $0.request.httpMethod == "PUT" }.map { $0.request.url!.lastPathComponent } == ["part0", "part1", "part1"])
  }

  @Test func postsWithoutAThumbnailThatFails() async throws {
    let (url, _) = try movie()
    defer { try? FileManager.default.removeItem(at: url) }
    let calls = Log<FakeGoogle.Call>()
    let sent = try await publisher(works(calls) { call in
      call.request.url!.path.hasSuffix("picture") ? (400, [:], #"{"message":"bad picture"}"#) : (0, [:], "")
    }).publish(url, post, thumbnail: Data("x".utf8)) { _, _ in }
    #expect(sent.url == link && sent.thumbnailProblem?.contains("bad picture") == true)
    // LinkedIn must not wait for the picture.
    let begun = calls.all.filter { $0.request.url!.query == "action=initializeUpload" }.map { String(decoding: $0.body, as: UTF8.self) }
    #expect(begun.count == 2 && begun[1].contains(#""uploadThumbnail":false"#))
  }

  @Test func postsWhenItMayNotAskForTheStatus() async throws {
    let (url, _) = try movie()
    defer { try? FileManager.default.removeItem(at: url) }
    let posts = Log<Int>()
    let sent = try await publisher(works { call in
      let path = call.request.url!.path
      if path.hasPrefix("/rest/videos/") { return (403, [:], #"{"message":"no"}"#) }
      if path == "/rest/posts", posts.add(1) < 5 { return (422, [:], #"{"message":"not ready"}"#) }
      return (0, [:], "")
    }).publish(url, post, thumbnail: nil) { _, _ in }
    #expect(sent.url == link && posts.all.count == 5)
  }

  @Test func neverPostsTwiceWhenTheAnswerIsLost() async throws {
    let (url, _) = try movie()
    defer { try? FileManager.default.removeItem(at: url) }
    for lost in [nil, (500, [:], "{}")] as [(Int, [String: String], String)?] {
      let posts = Log<Int>()
      let problem = await message {
        _ = try await publisher(works { call in
          guard call.request.url!.path == "/rest/posts" else { return (0, [:], "") }
          posts.add(1)
          return lost
        }).publish(url, post, thumbnail: nil) { _, _ in }
      }
      #expect(problem?.contains("Look at your LinkedIn profile") == true && posts.all.count == 1)
    }
  }

  @Test func cancellingBeforePostingPostsNothing() async throws {
    let (url, _) = try movie()
    defer { try? FileManager.default.removeItem(at: url) }
    let calls = Log<FakeGoogle.Call>()
    var sender = publisher(works(calls) { call in
      call.request.url!.path.hasPrefix("/rest/videos/") ? (200, [:], #"{"status":"PROCESSING"}"#) : (0, [:], "")
    })
    sender.checkEvery = 30
    let (steps, tell) = AsyncStream<Bool>.makeStream()
    let task = Task { [sender, post] in
      _ = try await sender.publish(url, post, thumbnail: nil) { step, _ in if step == .processing { tell.yield(true) } }
    }
    for await _ in steps { break }
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(!calls.all.contains { $0.request.url!.path == "/rest/posts" })
  }

  @Test func explainsProblems() async throws {
    let (url, _) = try movie()
    defer { try? FileManager.default.removeItem(at: url) }
    func result(_ change: @escaping FakeGoogle.Handler) async -> String? {
      await message { _ = try await publisher(works(Log(), change)).publish(url, post, thumbnail: nil) { _, _ in } }
    }
    for wrong in [place("www.linkedin.com.evil.example"), place(parts: [(0, 99)]), place(parts: [(0, 119_999), (130_000, 239_999)])] {
      #expect(await result { $0.request.url!.query == "action=initializeUpload" ? wrong : (0, [:], "") }?.contains("no usable address") == true)
    }
    #expect(await result { $0.request.url!.path.hasPrefix("/rest/videos/") ? (200, [:], #"{"status":"PROCESSING_FAILED","processingFailureReason":"why"}"#) : (0, [:], "") }
      == "LinkedIn could not use the video: why")
    #expect(await result { _ in (426, [:], #"{"code":"NONEXISTENT_VERSION","message":"x"}"#) }?.contains("Update RECedit") == true)
    #expect(await result { _ in (403, [:], #"{"message":"x"}"#) }?.contains("Share on LinkedIn") == true)
    #expect(await result { _ in nil }?.contains("http") == false)
    await #expect(throws: LinkedInPublisher.SignedOut.self) {
      _ = try await publisher(works { _ in (401, [:], "{}") }).publish(url, post, thumbnail: nil) { _, _ in }
    }
    let (small, _) = try movie(5000)
    defer { try? FileManager.default.removeItem(at: small) }
    #expect(await message { _ = try await publisher(works()).publish(small, post, thumbnail: nil) { _, _ in } }?.contains("too small") == true)
  }

  @Test func marksTextForLinkedIn() {
    func check(_ text: String, _ expected: String) { #expect(LinkedInPublisher.marked(text) == expected) }
    check("Plain text, नमस्ते 👋🏽\nline", "Plain text, नमस्ते 👋🏽\nline")
    check(#"a_b (c) [d] {e} <f> *g* ~h~ |i| @j \k"#, #"a\_b \(c\) \[d\] \{e\} \<f\> \*g\* \~h\~ \|i\| \@j \\k"#)
    check("#one #two_2\n#हिन्दी", "{hashtag|\\#|one} {hashtag|\\#|two\\_2}\n{hashtag|\\#|हिन्दी}")
    check("C# is #1, #a#b", "C\\# is \\#1, {hashtag|\\#|a}\\#b")
    check("https://x.y/a#b (#tag)", "https://x.y/a\\#b \\({hashtag|\\#|tag}\\)")
  }

  @Test func acceptsOnlyLinksToPosts() {
    #expect(LinkedInPublisher.postURL(link) == link)
    #expect(LinkedInPublisher.postURL("https://www.linkedin.com/posts/jo-doe_flutter-activity-7123456789012345678-AbCd?utm_source=share")
      == "https://www.linkedin.com/feed/update/urn:li:activity:7123456789012345678/")
    #expect(LinkedInPublisher.postURL("https://in.linkedin.com/feed/update/urn:li:share:7123456789012345678") == "https://www.linkedin.com/feed/update/urn:li:share:7123456789012345678/")
    for bad in ["", "http://www.linkedin.com/feed/update/urn:li:share:7123456789012345678/", "https://linkedin.com.evil.example/feed/update/urn:li:share:7123456789012345678/",
                "https://www.linkedin.com/in/jo-doe/", "https://a@www.linkedin.com/feed/update/urn:li:share:7123456789012345678/"] {
      #expect(LinkedInPublisher.postURL(bad) == nil)
    }
  }
}
