import Foundation

/// Sends one movie to LinkedIn and posts it on the user's own profile.
///
/// Nothing is visible on LinkedIn until the post is made. LinkedIn gives one address for each part of the movie,
/// so after a break only the broken part is sent again.
struct LinkedInPublisher: Sendable {
  enum Step: Sendable { case uploading, processing, publishing }

  struct Post: Sendable {
    let title: String
    /// As the user wrote it. Special characters are marked for LinkedIn here.
    let text: String
    let connectionsOnly: Bool
  }

  /// LinkedIn no longer accepts the connection.
  struct SignedOut: Error { let failure: MediaFailure }

  static let maxBytes = 500_000_000, minBytes = 75_000
  let login: LinkedInLogin
  var session = URLSession.publishing
  /// Seconds before each new attempt after a network problem.
  var waits: [Double] = [2, 10, 30]
  var checkEvery: Double = 10
  var checks = 180

  private var person: String { "urn:li:person:\(login.id)" }

  /// A link to a post on LinkedIn, in its plain form. Nil for anything else.
  static func postURL(_ text: String) -> String? {
    guard let parts = URLComponents(string: text), parts.scheme == "https", parts.user == nil, parts.port == nil,
          let host = parts.host?.lowercased(), host == "linkedin.com" || host.hasSuffix(".linkedin.com"),
          parts.path.hasPrefix("/feed/update/") || parts.path.hasPrefix("/posts/"),
          let found = parts.path.firstMatch(of: /(share|ugcPost|activity)[:-]([0-9]{10,25})(?![0-9])/) else { return nil }
    return "https://www.linkedin.com/feed/update/urn:li:\(found.1):\(found.2)/"
  }

  /// LinkedIn reads some characters as commands. Hashtags become real ones, all others stay as written.
  static func marked(_ text: String) -> String {
    func plain(_ text: Substring) -> String {
      text.reduce(into: "") { all, letter in
        if "\\|{}@[]()<>#*_~".contains(letter) { all.append("\\") }
        all.append(letter)
      }
    }
    var result = "", rest = text[...]
    while let found = rest.firstMatch(of: /(^|[^\p{L}\p{M}\p{N}_&\/])#(\p{N}*[\p{L}_][\p{L}\p{M}\p{N}_]*)/) {
      result += plain(rest[..<found.range.lowerBound]) + plain(found.1) + "{hashtag|\\#|\(plain(found.2))}"
      // What is left does not start a line, so its first "#" is no hashtag.
      rest = rest[found.range.upperBound...]
      if rest.first == "#" {
        result += "\\#"
        rest = rest.dropFirst()
      }
    }
    return result + plain(rest)
  }

  /// Returns the link of the post, if LinkedIn gave one, and what went wrong with the thumbnail.
  func publish(_ movie: URL, _ post: Post, thumbnail: Data?,
               step: @escaping @Sendable (Step, Double) -> Void) async throws -> (url: String?, thumbnailProblem: String?) {
    do {
      guard let size = try movie.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else {
        throw MediaFailure("The video could not be read.")
      }
      guard size >= Self.minBytes else { throw MediaFailure("The video is too small. LinkedIn wants at least 75 KB.") }
      guard size <= Self.maxBytes else {
        throw MediaFailure("The video has \(size / 1_000_000) MB. LinkedIn allows 500 MB. Choose a lower bitrate in Export.")
      }
      step(.uploading, 0)
      var place = try await begin(size, thumbnail: thumbnail != nil)
      var problem: String?
      if let thumbnail {
        do { try await send(thumbnail, toThumbnail: place) } catch let error where !Self.isCancelled(error) {
          problem = (LinkedInAPI.readable(error) as? MediaFailure)?.description ?? "LinkedIn did not take it."
          // LinkedIn would wait for the picture, so the video gets a new place without one.
          place = try await begin(size, thumbnail: false)
        }
      }
      let parts = try await send(movie, size, to: place) { step(.uploading, Double($0) / Double(size)) }
      try await finish(place, parts)
      step(.processing, 0)
      let sure = try await waitUntilReady(place.video)
      try Task.checkCancellation()
      step(.publishing, 0)
      // Cancelling must not leave open whether the post is public, so this part always runs to its end.
      let urn = try await Task { try await makePost(post, place.video, sure: sure) }.value
      return (urn.flatMap { Self.postURL("https://www.linkedin.com/feed/update/\($0)/") }, problem)
    } catch let error as LinkedInAPI.Problem where error.signedOut {
      throw SignedOut(failure: error.failure)
    } catch { throw LinkedInAPI.readable(error) }
  }

  private static func isCancelled(_ error: Error) -> Bool {
    error is CancellationError || (error as? URLError)?.code == .cancelled
  }

  private static func isTemporary(_ error: Error) -> Bool {
    if let error = error as? URLError { return error.code != .cancelled }
    return (error as? LinkedInAPI.Problem)?.temporary == true
  }

  private func again<Value>(_ work: () async throws -> Value) async throws -> Value {
    var attempt = 0
    while true {
      do { return try await work() } catch where Self.isTemporary(error) && attempt < waits.count {
        try await Task.sleep(for: .seconds(waits[attempt]))
        attempt += 1
      }
    }
  }

  private struct Place: Decodable {
    struct Part: Decodable { let uploadUrl: String; let firstByte: Int; let lastByte: Int }
    let video: String
    let uploadToken: String?
    let thumbnailUploadUrl: String?
    let uploadInstructions: [Part]
  }

  private func begin(_ size: Int, thumbnail: Bool) async throws -> Place {
    struct Answer: Decodable { let value: Place }
    let body = try JSONSerialization.data(withJSONObject: ["initializeUploadRequest": [
      "owner": person, "fileSizeBytes": size, "uploadCaptions": false, "uploadThumbnail": thumbnail,
    ] as [String: Any]])
    let place = try await again {
      try await LinkedInAPI.read(Answer.self,
        LinkedInAPI.request("rest/videos?action=initializeUpload", body, token: login.token), session).value
    }
    var next = 0
    for part in place.uploadInstructions {
      guard part.firstByte == next, part.lastByte >= next, part.lastByte - next < 64 << 20 else { next = -1; break }
      next = part.lastByte + 1
    }
    guard next >= size, place.video.wholeMatch(of: /urn:li:video:[A-Za-z0-9_-]{1,100}/) != nil else {
      throw MediaFailure("LinkedIn gave no usable address for the upload.")
    }
    return place
  }

  /// The addresses come from LinkedIn, and only LinkedIn may get the video.
  private func put(_ data: Data, to address: String, picture: Bool = false,
                   sent: @escaping @Sendable (Int64) -> Void = { _ in }) async throws -> HTTPURLResponse {
    guard let url = URL(string: address), url.scheme == "https", url.user == nil, url.port == nil,
          let host = url.host?.lowercased(), host == "linkedin.com" || host.hasSuffix(".linkedin.com") else {
      throw MediaFailure("LinkedIn gave no usable address for the upload.")
    }
    var request = URLRequest(url: url)
    request.httpMethod = "PUT"
    request.timeoutInterval = 120
    request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
    if picture { request.setValue("STILLIMAGE", forHTTPHeaderField: "media-type-family") }
    let (answer, response) = try await session.upload(for: request, from: data, delegate: SendWatcher(sent))
    guard let response = response as? HTTPURLResponse, (200...299).contains(response.statusCode) else {
      let status = (response as? HTTPURLResponse)?.statusCode ?? 0
      let problem = LinkedInAPI.problem(answer, status)
      // These addresses know no sign-in, so a refusal says nothing about the connection.
      throw problem.signedOut || status == 403
        ? LinkedInAPI.Problem(failure: MediaFailure("LinkedIn did not take the video (error \(status)). Try again."), status: status)
        : problem
    }
    return response
  }

  private func send(_ picture: Data, toThumbnail place: Place) async throws {
    guard let address = place.thumbnailUploadUrl else { throw MediaFailure("LinkedIn gave no address for the thumbnail.") }
    _ = try await again { try await put(picture, to: address, picture: true) }
  }

  private func send(_ movie: URL, _ size: Int, to place: Place, sent: @escaping @Sendable (Int64) -> Void) async throws -> [String] {
    let file = try FileHandle(forReadingFrom: movie)
    defer { try? file.close() }
    var tags: [String] = []
    for part in place.uploadInstructions where part.firstByte < size {
      let wanted = min(part.lastByte + 1, size) - part.firstByte
      try file.seek(toOffset: UInt64(part.firstByte))
      guard let data = try file.read(upToCount: wanted), data.count == wanted else {
        throw MediaFailure("The video could not be read.")
      }
      let before = Int64(part.firstByte)
      let answer = try await again { try await put(data, to: part.uploadUrl) { sent(before + $0) } }
      guard let tag = answer.value(forHTTPHeaderField: "ETag")?.trimmingCharacters(in: .init(charactersIn: "\"")), !tag.isEmpty else {
        throw MediaFailure("LinkedIn did not confirm a part of the video.")
      }
      tags.append(tag)
    }
    return tags
  }

  private func finish(_ place: Place, _ parts: [String]) async throws {
    let body = try JSONSerialization.data(withJSONObject: ["finalizeUploadRequest": [
      "video": place.video, "uploadToken": place.uploadToken ?? "", "uploadedPartIds": parts,
    ] as [String: Any]])
    var lost = false
    try await again {
      do {
        _ = try await LinkedInAPI.answer(LinkedInAPI.request("rest/videos?action=finalizeUpload", body, token: login.token), session)
      } catch let error as LinkedInAPI.Problem where lost && error.status == 400 {
        // An earlier try may have worked without its answer arriving. The video's status shows it.
      } catch {
        if error is URLError { lost = true }
        throw error
      }
    }
  }

  /// False when LinkedIn does not let this app ask. Then only posting shows whether the video is ready.
  private func waitUntilReady(_ video: String) async throws -> Bool {
    struct Answer: Decodable { let status: String; let processingFailureReason: String? }
    for _ in 0..<checks {
      do {
        let now = try await LinkedInAPI.read(Answer.self,
          LinkedInAPI.request("rest/videos/\(LinkedInAPI.encoded(video))", token: login.token), session)
        switch now.status {
        case "AVAILABLE": return true
        case "PROCESSING_FAILED":
          throw MediaFailure("LinkedIn could not use the video: \((now.processingFailureReason ?? "no reason given").prefix(300))")
        default: break
        }
      } catch let error as LinkedInAPI.Problem where error.status == 403 {
        try await Task.sleep(for: .seconds(checkEvery))
        return false
      } catch where Self.isTemporary(error) {}
      try await Task.sleep(for: .seconds(checkEvery))
    }
    throw MediaFailure("LinkedIn is still preparing the video after a long time. Nothing was posted. Try again later.")
  }

  private func makePost(_ post: Post, _ video: String, sure: Bool) async throws -> String? {
    var media = ["id": video]
    if !post.title.isEmpty { media["title"] = String(post.title.prefix(200)) }
    let body = try JSONSerialization.data(withJSONObject: [
      "author": person, "commentary": Self.marked(post.text), "visibility": post.connectionsOnly ? "CONNECTIONS" : "PUBLIC",
      "distribution": ["feedDistribution": "MAIN_FEED", "targetEntities": [String](), "thirdPartyDistributionChannels": [String]()] as [String: Any],
      "content": ["media": media], "lifecycleState": "PUBLISHED", "isReshareDisabledByAuthor": false,
    ] as [String: Any])
    var attempt = 0
    while true {
      do {
        let (_, response) = try await LinkedInAPI.answer(LinkedInAPI.request("rest/posts", body, token: login.token), session)
        return response.value(forHTTPHeaderField: "x-restli-id")
      } catch {
        // LinkedIn cannot be asked whether a post exists, so only what surely made none is sent again.
        let never: Set<URLError.Code> = [.notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed]
        let status = (error as? LinkedInAPI.Problem)?.status
        let refused = status == 429 || (!sure && [400, 404, 422].contains(status ?? 0))
        let unsent = (error as? URLError).map { never.contains($0.code) } ?? false
        if (error is URLError && !unsent) || (status ?? 0) >= 500 {
          throw MediaFailure("The connection broke while posting. Look at your LinkedIn profile before you post again: the post may be there.")
        }
        // A video that could not be asked about may need some more minutes.
        let pauses = sure || status == 429 || unsent ? waits : Array(repeating: checkEvery, count: 12)
        guard refused || unsent, attempt < pauses.count else { throw error }
        try await Task.sleep(for: .seconds(pauses[attempt]))
        attempt += 1
      }
    }
  }
}
