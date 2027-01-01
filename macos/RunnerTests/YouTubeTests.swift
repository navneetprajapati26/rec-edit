import AppKit
import Foundation
import Testing
@testable import RECedit

/// Answers requests in place of Google. Each test has its own, found by a header.
private final class FakeGoogle: URLProtocol, @unchecked Sendable {
  struct Call {
    let request: URLRequest
    let body: Data
    func header(_ name: String) -> String? { request.value(forHTTPHeaderField: name) }
    var form: [String: String] {
      Dictionary(uniqueKeysWithValues: String(decoding: body, as: UTF8.self).split(separator: "&").map {
        let pair = $0.split(separator: "=", maxSplits: 1)
        return (String(pair[0]), String(pair[1]).removingPercentEncoding!)
      })
    }
  }
  /// Nil drops the connection.
  typealias Handler = (Call) -> (Int, [String: String], String)?
  private static let lock = NSLock()
  nonisolated(unsafe) private static var handlers: [String: Handler] = [:]

  static func session(_ handler: @escaping Handler) -> URLSession {
    let id = UUID().uuidString
    lock.withLock { handlers[id] = handler }
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [FakeGoogle.self]
    configuration.httpAdditionalHeaders = ["X-Test": id]
    return URLSession(configuration: configuration)
  }

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    var body = request.httpBody ?? Data()
    if let stream = request.httpBodyStream {
      stream.open()
      var buffer = [UInt8](repeating: 0, count: 65536)
      while true {
        let count = stream.read(&buffer, maxLength: buffer.count)
        if count <= 0 { break }
        body.append(buffer, count: count)
      }
      stream.close()
    }
    let id = request.value(forHTTPHeaderField: "X-Test") ?? ""
    let handler = Self.lock.withLock { Self.handlers[id] }
    guard let (status, headers, text) = handler?(Call(request: request, body: body)) else {
      client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
      return
    }
    let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(text.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
}

private final class MemoryStore: SecretStore, @unchecked Sendable {
  private let lock = NSLock()
  private var values: [String: Data] = [:]
  func has(_ name: String) -> Bool { read(name) != nil }
  func read(_ name: String) -> Data? { lock.withLock { values[name] } }
  func save(_ value: Data, as name: String) { lock.withLock { values[name] = value } }
  func delete(_ name: String) { lock.withLock { values[name] = nil } }
}

private final class Log<Value>: @unchecked Sendable {
  private let lock = NSLock()
  private var items: [Value] = []
  var all: [Value] { lock.withLock { items } }
  @discardableResult func add(_ item: Value) -> Int { lock.withLock { items.append(item); return items.count } }
}

struct YouTubeTests {
  private let clientFile = Data(#"{"installed":{"client_id":"1-test.apps.googleusercontent.com","client_secret":"example","token_uri":"https://elsewhere.example/token"}}"#.utf8)
  private let address = "https://www.googleapis.com/upload/youtube/v3/videos?upload_id=1"

  private func message(_ work: () async throws -> Void) async -> String? {
    do { try await work(); return nil } catch { return (error as? MediaFailure)?.description ?? "\(error)" }
  }

  private func query(_ url: URL) -> [String: String] {
    Dictionary(uniqueKeysWithValues: URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value!) })
  }

  private func movie(_ bytes: Int) throws -> (URL, Data) {
    let data = Data((0..<bytes).map { UInt8($0 % 251) })
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try data.write(to: url)
    return (url, data)
  }

  private func uploader(_ session: URLSession) -> YouTubeUploader {
    YouTubeUploader(session: session, partSize: 1000, waits: [0, 0, 0]) { "access" }
  }

  // MARK: - Google's file

  @Test func readsOnlyDesktopClients() async throws {
    let client = try GoogleClient(file: clientFile)
    #expect(client.id == "1-test.apps.googleusercontent.com")
    #expect(client.secret == "example")
    let web = await message { _ = try GoogleClient(file: Data(#"{"web":{"client_id":"1.apps.googleusercontent.com"}}"#.utf8)) }
    #expect(web?.contains("Desktop app") == true)
    for bad in ["", "[]", "{}", #"{"installed":{"client_id":"someone"}}"#] {
      #expect(throws: MediaFailure.self) { try GoogleClient(file: Data(bad.utf8)) }
    }
  }

  // MARK: - Sign-in

  @Test func signsInThroughTheBrowserAndRenewsAccess() async throws {
    let store = MemoryStore(), calls = Log<[String: String]>()
    let google = GoogleConnection(store: store, session: FakeGoogle.session { call in
      #expect(call.request.url?.absoluteString == "https://oauth2.googleapis.com/token")
      calls.add(call.form)
      return call.form["grant_type"] == "authorization_code"
        ? (200, [:], #"{"access_token":"first","expires_in":30,"refresh_token":"lasting","scope":"\#(SignInRequest.scope)"}"#)
        : (200, [:], #"{"access_token":"second","expires_in":3600}"#)
    })
    try await google.use(GoogleClient(file: clientFile))
    let pages = Log<URL>()
    try await google.connect { url in
      pages.add(url)
      let fields = query(url)
      let redirect = fields["redirect_uri"]!
      #expect(redirect.hasPrefix("http://127.0.0.1:"))
      // Another page on this Mac guessing the port does not get through.
      let wrong = try? await URLSession.shared.data(from: URL(string: "\(redirect)/?code=bad&state=guess")!)
      #expect((wrong?.1 as? HTTPURLResponse)?.statusCode == 404)
      let right = try? await URLSession.shared.data(from: URL(string: "\(redirect)/?state=\(fields["state"]!)&code=4%2Fgood")!)
      #expect((right?.1 as? HTTPURLResponse)?.statusCode == 200)
      return true
    }
    let asked = query(try #require(pages.all.first))
    #expect(asked["scope"] == SignInRequest.scope)
    #expect(asked["code_challenge_method"] == "S256")
    let sent = try #require(calls.all.first)
    #expect(sent["code"] == "4/good")
    #expect(sent["client_secret"] == "example")
    #expect(sent["redirect_uri"] == asked["redirect_uri"])
    #expect(asked["code_challenge"] != sent["code_verifier"])
    #expect(try await google.status() == (true, true, true, true))
    #expect(store.read("refreshToken") == Data("lasting".utf8))

    // The first token is already ending, so a new one is fetched, once.
    #expect(try await google.accessToken() == "second")
    #expect(try await google.accessToken() == "second")
    #expect(calls.all.count == 2)
    #expect(calls.all.last?["refresh_token"] == "lasting")
  }

  @Test func refusingAccessConnectsNothing() async throws {
    let store = MemoryStore()
    let google = GoogleConnection(store: store, session: FakeGoogle.session { _ in
      Issue.record("No token may be asked for.")
      return nil
    })
    try await google.use(GoogleClient(file: clientFile))
    let text = await message {
      try await google.connect { url in
        let fields = query(url)
        _ = try? await URLSession.shared.data(from: URL(string: "\(fields["redirect_uri"]!)/?error=access_denied&state=\(fields["state"]!)")!)
        return true
      }
    }
    #expect(text?.contains("not allowed") == true)
    #expect(store.read("refreshToken") == nil)
  }

  @Test func cancellingTheSignInEndsIt() async throws {
    let google = GoogleConnection(store: MemoryStore(), session: FakeGoogle.session { _ in nil })
    try await google.use(GoogleClient(file: clientFile))
    let (opened, sink) = AsyncStream<Void>.makeStream()
    let task = Task { try await google.connect { _ in sink.yield(); return true } }
    for await _ in opened { break }
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
  }

  @Test func anEndedConnectionIsForgotten() async throws {
    let store = MemoryStore()
    store.save(Data("old".utf8), as: "refreshToken")
    store.save(try JSONEncoder().encode(GoogleClient(file: clientFile)), as: "client")
    let google = GoogleConnection(store: store, session: FakeGoogle.session { _ in (400, [:], #"{"error":"invalid_grant"}"#) })
    let text = await message { _ = try await google.accessToken() }
    #expect(text?.contains("Connect YouTube again") == true)
    #expect(try await google.status() == (true, false, false, false))
  }

  @Test func disconnectingForgetsTheTokenEvenOffline() async throws {
    let store = MemoryStore()
    store.save(Data("lasting".utf8), as: "refreshToken")
    store.save(try JSONEncoder().encode(GoogleClient(file: clientFile)), as: "client")
    let google = GoogleConnection(store: store, session: FakeGoogle.session { _ in nil })
    #expect(await message { try await google.disconnect() }?.contains("myaccount.google.com") == true)
    #expect(try await google.status() == (true, false, false, false))
  }

  // MARK: - Upload

  @Test func sendsDetailsAndEveryByteInParts() async throws {
    let (file, bytes) = try movie(2500)
    defer { try? FileManager.default.removeItem(at: file) }
    let parts = Log<FakeGoogle.Call>(), fractions = Log<Double>()
    let session = FakeGoogle.session { [address] call in
      #expect(call.header("Authorization") == "Bearer access")
      if call.request.httpMethod == "POST" {
        #expect(call.header("X-Upload-Content-Length") == "2500")
        let json = try? JSONSerialization.jsonObject(with: call.body) as? [String: [String: Any]]
        #expect(json?["snippet"]?["title"] as? String == "A \"title\" ✓")
        #expect(json?["snippet"]?["description"] as? String == "Line 1\nLine 2")
        #expect(json?["snippet"]?["tags"] as? [String] == ["swift", "screen recording"])
        #expect(json?["status"]?["privacyStatus"] as? String == "private")
        #expect(json?["status"]?["selfDeclaredMadeForKids"] as? Bool == false)
        return (200, ["Location": address], "")
      }
      switch parts.add(call) {
      case 1: return (308, ["Range": "bytes=0-999"], "")
      case 2: return (308, ["Range": "bytes=0-1999"], "")
      default: return (201, [:], #"{"id":"abc_-1","snippet":{"channelTitle":"My channel"},"status":{"privacyStatus":"private"}}"#)
      }
    }
    let details = try YouTubeUploader.details(YouTubeVideo(title: "A \"title\" ✓", about: "Line 1\nLine 2",
      tags: ["swift", "screen recording"], visibility: .onlyMe, madeForKids: false))
    let video = try await uploader(session).upload(file, details: details) { fractions.add($0) }
    #expect(video.id == "abc_-1")
    #expect(video.snippet?.channelTitle == "My channel")
    #expect(parts.all.map { $0.header("Content-Range") } == ["bytes 0-999/2500", "bytes 1000-1999/2500", "bytes 2000-2499/2500"])
    #expect(parts.all.reduce(Data()) { $0 + $1.body } == bytes)
    #expect(fractions.all.last == 1)
    #expect(fractions.all.allSatisfy { (0...1).contains($0) })
  }

  @Test func continuesWhereALostConnectionStopped() async throws {
    let (file, bytes) = try movie(2500)
    defer { try? FileManager.default.removeItem(at: file) }
    let parts = Log<FakeGoogle.Call>()
    let session = FakeGoogle.session { [address] call in
      if call.request.httpMethod == "POST" { return (200, ["Location": address], "") }
      switch parts.add(call) {
      case 1: return (308, ["Range": "bytes=0-999"], "")
      case 2: return nil
      case 3: return (503, [:], "")
      case 4: return (308, ["Range": "bytes=0-1499"], "")
      default: return (200, [:], #"{"id":"abc"}"#)
      }
    }
    #expect(try await uploader(session).upload(file, details: Data(), progress: { _ in }).id == "abc")
    #expect(parts.all.map { $0.header("Content-Range") }
      == ["bytes 0-999/2500", "bytes 1000-1999/2500", "bytes */2500", "bytes */2500", "bytes 1500-2499/2500"])
    #expect(parts.all.last?.body == bytes[1500...])
  }

  @Test func aLostLastAnswerDoesNotUploadTwice() async throws {
    let (file, _) = try movie(500)
    defer { try? FileManager.default.removeItem(at: file) }
    let parts = Log<FakeGoogle.Call>()
    let session = FakeGoogle.session { [address] call in
      if call.request.httpMethod == "POST" { return (200, ["Location": address], "") }
      return parts.add(call) == 1 ? nil : (200, [:], #"{"id":"abc"}"#)
    }
    #expect(try await uploader(session).upload(file, details: Data(), progress: { _ in }).id == "abc")
    #expect(parts.all.map { $0.header("Content-Range") } == ["bytes 0-499/500", "bytes */500"])
  }

  @Test func givesUpAfterRepeatedFailures() async throws {
    let (file, _) = try movie(500)
    defer { try? FileManager.default.removeItem(at: file) }
    let session = FakeGoogle.session { [address] call in
      call.request.httpMethod == "POST" ? (200, ["Location": address], "") : nil
    }
    let text = await message { _ = try await uploader(session).upload(file, details: Data(), progress: { _ in }) }
    #expect(text?.contains("connection to YouTube was lost") == true)
  }

  @Test func sendsTheMovieOnlyToGoogle() async throws {
    let (file, _) = try movie(500)
    defer { try? FileManager.default.removeItem(at: file) }
    for other in ["https://elsewhere.example/upload", "http://www.googleapis.com/upload", "https://evilgoogleapis.com/"] {
      let session = FakeGoogle.session { call in
        #expect(call.request.httpMethod == "POST")
        return (200, ["Location": other], "")
      }
      #expect(await message { _ = try await uploader(session).upload(file, details: Data(), progress: { _ in }) } != nil)
    }
  }

  @Test(arguments: [
    (403, "accessNotConfigured", "Enable it"), (403, "quotaExceeded", "tomorrow"),
    (400, "uploadLimitExceeded", "no more uploads"), (401, "youtubeSignupRequired", "no YouTube channel"),
    (400, "invalidTags", "From YouTube"),
  ])
  func explainsRefusals(status: Int, reason: String, expected: String) async throws {
    let (file, _) = try movie(10)
    defer { try? FileManager.default.removeItem(at: file) }
    let session = FakeGoogle.session { _ in
      (status, [:], #"{"error":{"message":"From YouTube","errors":[{"reason":"\#(reason)"}]}}"#)
    }
    let text = await message { _ = try await uploader(session).upload(file, details: Data(), progress: { _ in }) }
    #expect(text?.contains(expected) == true)
  }

  // MARK: - Thumbnail

  private let png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])

  @Test func sendsTheThumbnailToItsVideo() async throws {
    let calls = Log<FakeGoogle.Call>()
    let session = FakeGoogle.session { call in
      // A new video can be unknown for a moment.
      switch calls.add(call) {
      case 1: (404, [:], "")
      case 2: nil
      default: (200, [:], "{}")
      }
    }
    try await uploader(session).setThumbnail(YouTubeThumbnail(png), of: "abc_-1", isNew: true)
    #expect(calls.all.count == 3)
    let call = try #require(calls.all.last)
    #expect(call.request.url?.host == "www.googleapis.com")
    #expect(call.request.url?.path == "/upload/youtube/v3/thumbnails/set")
    #expect(query(call.request.url!)["videoId"] == "abc_-1")
    #expect(call.header("Authorization") == "Bearer access")
    #expect(call.header("Content-Type") == "image/png")
    #expect(call.body == png)
  }

  @Test(arguments: [
    (404, "videoNotFound", "did not find this video"), (403, "forbidden", "youtube.com/verify"),
    (403, "quotaExceeded", "tomorrow"), (429, "uploadRateLimitExceeded", "no more thumbnails"),
    (400, "invalidImage", "refused the thumbnail: From YouTube"),
  ])
  func explainsARefusedThumbnail(status: Int, reason: String, expected: String) async throws {
    let calls = Log<FakeGoogle.Call>()
    let session = FakeGoogle.session { call in
      calls.add(call)
      return (status, [:], #"{"error":{"message":"From YouTube","errors":[{"reason":"\#(reason)"}]}}"#)
    }
    let text = await message { try await uploader(session).setThumbnail(YouTubeThumbnail(png), of: "abc", isNew: false) }
    #expect(text?.contains(expected) == true, "\(text ?? "no error")")
    #expect(calls.all.count == 1)
    #expect(await message { try await uploader(session).setThumbnail(YouTubeThumbnail(png), of: "a&b=c", isNew: false) } != nil)
    #expect(calls.all.count == 1)
  }

  @Test func convertsOnlyWhatYouTubeDoesNotAccept() throws {
    #expect(try YouTubeThumbnail(png).data == png)
    let context = CGContext(data: nil, width: 4, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let tiff = NSBitmapImageRep(cgImage: context.makeImage()!).tiffRepresentation!
    let converted = try YouTubeThumbnail(tiff)
    #expect(converted.type == "image/png")
    #expect(NSBitmapImageRep(data: converted.data)?.pixelsWide == 4)
    #expect(throws: MediaFailure.self) { try YouTubeThumbnail(Data("no picture".utf8)) }
  }

  @Test func remembersTheVideoInTheProjectFolder() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let storage = ProjectStorageService(base: base, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    let id = try await storage.create(layout: .init()).0.id
    #expect(try await storage.youTubeRecord(id) == nil)
    let record = ProjectStorageService.YouTubeRecord(videoId: "abc", channel: "Mine", visibility: "private", uploadedMs: 5)
    try await storage.saveYouTubeRecord(record, for: id)
    #expect(try await storage.youTubeRecord(id) == record)
    #expect(await storage.youTubeProjects() == ["abc": [id]])
    await storage.updateYouTubeRecords(of: "abc", visibility: "private", publishAtMs: 9)
    await storage.updateYouTubeRecords(of: "other", visibility: "public", publishAtMs: nil)
    let moved = try await storage.youTubeRecord(id)
    #expect(moved?.publishAtMs == 9)
    #expect(moved?.channel == "Mine" && moved?.uploadedMs == 5)
    try await storage.saveYouTubeRecord(nil, for: id)
    #expect(try await storage.youTubeRecord(id) == nil)
  }

  // MARK: - Schedule

  @Test func aScheduledVideoStaysPrivateUntilItsTime() throws {
    func status(_ visibility: YouTubeVisibility, _ time: Int64?) throws -> [String: Any]? {
      let data = try YouTubeUploader.details(YouTubeVideo(title: "A", about: "", tags: [], visibility: visibility,
        publishAtMs: time, madeForKids: false))
      return (try JSONSerialization.jsonObject(with: data) as? [String: [String: Any]])?["status"]
    }
    let scheduled = try status(.scheduled, 1_800_000_000_000)
    #expect(scheduled?["privacyStatus"] as? String == "private")
    #expect(scheduled?["publishAt"] as? String == "2027-01-15T08:00:00Z")
    // A left-over time must never publish another kind of video.
    #expect(try status(.onlyMe, 1_800_000_000_000)?["publishAt"] == nil)
    #expect(throws: MediaFailure.self) { try status(.scheduled, nil) }

    for text in ["2027-01-15T08:00:00Z", "2027-01-15T08:00:00.000Z"] {
      let saved = YouTubeUploader.visibility(.init(privacyStatus: "private", publishAt: text))
      #expect(saved.0 == .scheduled)
      #expect(saved.publishAtMs == 1_800_000_000_000)
    }
    #expect(YouTubeUploader.visibility(.init(privacyStatus: "private", publishAt: nil)).0 == .onlyMe)
  }

  // MARK: - Channel

  @Test func anOlderConnectionStillUploadsButDoesNotRead() async throws {
    let store = MemoryStore()
    store.save(Data("old".utf8), as: "refreshToken")
    store.save(try JSONEncoder().encode(GoogleClient(file: clientFile)), as: "client")
    #expect(try await GoogleConnection(store: store).status() == (true, true, false, false))
  }

  @Test func readsTheChannelAndItsVideos() async throws {
    let calls = Log<URL>()
    let session = FakeGoogle.session { call in
      let url = call.request.url!
      calls.add(url)
      #expect(call.request.httpMethod == "GET")
      #expect(call.header("Authorization") == "Bearer access")
      switch url.lastPathComponent {
      case "channels":
        return (200, [:], #"{"items":[{"id":"UC1","snippet":{"title":"Mine","customUrl":"@mine"},"statistics":{"subscriberCount":"1230","hiddenSubscriberCount":false,"viewCount":"99","videoCount":"2"},"contentDetails":{"relatedPlaylists":{"uploads":"UU1"}}}]}"#)
      case "playlistItems":
        return (200, [:], #"{"items":[{"contentDetails":{"videoId":"a"}},{"contentDetails":{"videoId":"b"}}]}"#)
      default:
        return (200, [:], #"{"items":[{"id":"a","snippet":{"title":"Later","publishedAt":"2027-01-01T00:00:00Z"},"status":{"privacyStatus":"private","publishAt":"2027-01-15T08:00:00Z"},"statistics":{"viewCount":"0"}},{"id":"b","snippet":{"title":"Out"},"status":{"privacyStatus":"public"},"statistics":{"viewCount":"7"}}]}"#)
      }
    }
    let channel = try await YouTubeChannelClient(session: session) { "access" }.read()
    #expect(channel.handle == "@mine")
    #expect(channel.subscribers == 1230)
    #expect(channel.videos.map(\.title) == ["Later", "Out"])
    #expect(channel.videos[0].visibility == .scheduled)
    #expect(channel.videos[0].publishAtMs == 1_800_000_000_000)
    #expect(channel.videos[1].visibility == .everyone)
    #expect(channel.videos[1].views == 7)
    #expect(calls.all.allSatisfy { $0.host == "www.googleapis.com" })
    #expect(query(calls.all[1])["playlistId"] == "UU1")
    #expect(query(calls.all[2])["id"] == "a,b")
  }

  @Test func aHiddenCountAndAnEmptyChannelAreFine() async throws {
    let session = FakeGoogle.session { call in
      call.request.url!.lastPathComponent == "channels"
        ? (200, [:], #"{"items":[{"id":"UC1","statistics":{"subscriberCount":"0","hiddenSubscriberCount":true},"contentDetails":{"relatedPlaylists":{"uploads":"UU1"}}}]}"#)
        : (404, [:], #"{"error":{"errors":[{"reason":"playlistNotFound"}]}}"#)
    }
    let channel = try await YouTubeChannelClient(session: session) { "access" }.read()
    #expect(channel.subscribers == nil)
    #expect(channel.videos.isEmpty)
  }

  @Test func explainsWhyTheChannelIsNotShown() async throws {
    func text(_ answer: (Int, [String: String], String)?) async -> String? {
      let session = FakeGoogle.session { _ in answer }
      return await message { _ = try await YouTubeChannelClient(session: session) { "access" }.read() }
    }
    #expect(await text((403, [:], #"{"error":{"errors":[{"reason":"insufficientPermissions"}]}}"#))?.contains("Connect YouTube again") == true)
    #expect(await text((200, [:], #"{"items":[]}"#))?.contains("no YouTube channel") == true)
    #expect(await text((503, [:], ""))?.contains("Try again later") == true)
    #expect(await text(nil)?.contains("could not be reached") == true)
  }

  // MARK: - New time

  private static let old = #"{"items":[{"id":"abc","status":{"uploadStatus":"processed","privacyStatus":"private","publishAt":"2099-01-01T08:00:00Z","license":"creativeCommon","embeddable":true,"publicStatsViewable":true,"madeForKids":false,"selfDeclaredMadeForKids":false}}]}"#

  @Test func movesTheTimeAndKeepsTheRest() async throws {
    let calls = Log<FakeGoogle.Call>()
    let session = FakeGoogle.session { call in
      calls.add(call)
      return (200, [:], Self.old)
    }
    try await YouTubeChannelClient(session: session) { "access" }.reschedule("abc", to: 4_102_444_800_000)
    #expect(calls.all.map(\.request.httpMethod) == ["GET", "PUT"])
    let call = try #require(calls.all.last)
    #expect(query(call.request.url!) == ["part": "status"])
    let body = try JSONSerialization.jsonObject(with: call.body) as? [String: Any]
    let status = body?["status"] as? [String: Any]
    #expect(body?["id"] as? String == "abc")
    #expect(status?["publishAt"] as? String == "2100-01-01T00:00:00Z")
    #expect(status?["privacyStatus"] as? String == "private")
    #expect(status?["license"] as? String == "creativeCommon")
    #expect(status?["embeddable"] as? Bool == true)
    #expect(status?["publicStatsViewable"] as? Bool == true)
    #expect(status?["selfDeclaredMadeForKids"] as? Bool == false)
    // Only YouTube sets these.
    #expect(status?["uploadStatus"] == nil && status?["madeForKids"] == nil)
  }

  @Test(arguments: [
    (old, Int64(1000), "future"),
    (#"{"items":[{"id":"abc","status":{"privacyStatus":"public"}}]}"#, 4_102_444_800_000, "not scheduled any more"),
    (#"{"items":[{"id":"abc","status":{"privacyStatus":"private"}}]}"#, 4_102_444_800_000, "not scheduled any more"),
    (#"{"items":[]}"#, 4_102_444_800_000, "not on your channel"),
  ])
  func neverPublishesByAccident(answer: String, time: Int64, expected: String) async throws {
    let calls = Log<FakeGoogle.Call>()
    let session = FakeGoogle.session { call in
      calls.add(call)
      return (200, [:], answer)
    }
    let text = await message { try await YouTubeChannelClient(session: session) { "access" }.reschedule("abc", to: time) }
    #expect(text?.contains(expected) == true, "\(text ?? "no error")")
    #expect(calls.all.count == 1)
  }
}
