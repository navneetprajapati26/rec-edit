import Foundation

/// Sends one movie to Instagram and publishes it as a Reel.
///
/// Nothing is visible on Instagram until `publish`. A sent video that is not published ends after 24 hours,
/// so a broken upload simply starts again with a new one.
struct InstagramPublisher: Sendable {
  enum Step: Sendable { case uploading, processing, publishing }

  /// Meta no longer accepts the connection.
  struct SignedOut: Error { let failure: MediaFailure }

  static let maxBytes = 300_000_000
  let login: InstagramLogin
  var session = URLSession.publishing
  /// Seconds before each new attempt after a network problem.
  var waits: [Double] = [2, 10]
  /// Meta asks for few questions, and allows 200 an hour.
  var checkEvery: Double = 20
  var checks = 90

  static func isId(_ text: String) -> Bool {
    (1...40).contains(text.count) && text.allSatisfy { $0.isASCII && $0.isNumber }
  }

  /// A link to a post on Instagram, in its plain form. Nil for anything else.
  static func postURL(_ text: String) -> String? {
    guard let parts = URLComponents(string: text), parts.scheme == "https", parts.user == nil, parts.port == nil,
          let host = parts.host?.lowercased(), host == "instagram.com" || host == "www.instagram.com" else { return nil }
    let path = parts.path.split(separator: "/").map(String.init)
    guard let at = path.firstIndex(where: { ["reel", "reels", "p", "tv"].contains($0) }), at <= 1, path.count > at + 1,
          path[at + 1].range(of: "^[A-Za-z0-9_-]{5,60}$", options: .regularExpression) != nil else { return nil }
    return "https://www.instagram.com/\(path[at] == "p" ? "p" : "reel")/\(path[at + 1])/"
  }

  /// Returns the id of the Reel. Nil when it is public, but Instagram's answer got lost.
  func publish(_ movie: URL, caption: String, coverMs: Int64,
               step: @escaping @Sendable (Step, Double) -> Void) async throws -> String? {
    do {
      guard let size = try movie.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else {
        throw MediaFailure("The video could not be read.")
      }
      guard size <= Self.maxBytes else {
        throw MediaFailure("The video has \(size / 1_000_000) MB. Instagram allows 300 MB. Choose a lower bitrate in Export.")
      }
      let container = try await send(movie, size, caption, coverMs, step)
      step(.processing, 0)
      let already = try await waitUntilReady(container)
      try Task.checkCancellation()
      if already { return nil }
      step(.publishing, 0)
      // Cancelling must not leave open whether the Reel is public, so this part always runs to its end.
      return try await Task { try await makePublic(container) }.value
    } catch let error as MetaGraph.Problem where error.signedOut {
      throw SignedOut(failure: error.failure)
    } catch { throw MetaGraph.readable(error) }
  }

  private func isTemporary(_ error: Error) -> Bool {
    if let error = error as? URLError { return error.code != .cancelled }
    return (error as? MetaGraph.Problem)?.temporary == true
  }

  private func send(_ movie: URL, _ size: Int, _ caption: String, _ coverMs: Int64,
                    _ step: @escaping @Sendable (Step, Double) -> Void) async throws -> String {
    var attempt = 0
    while true {
      do {
        step(.uploading, 0)
        let (id, address) = try await container(caption, coverMs)
        try await upload(movie, size, to: address) { step(.uploading, Double($0) / Double(size)) }
        return id
      } catch where isTemporary(error) && attempt < waits.count {
        try await Task.sleep(for: .seconds(waits[attempt]))
        attempt += 1
      }
    }
  }

  private func container(_ caption: String, _ coverMs: Int64) async throws -> (String, URL) {
    struct Answer: Decodable { let id: String; let uri: String }
    let answer = try await MetaGraph.read(Answer.self, MetaGraph.request("\(login.id)/media", [
      "media_type": "REELS", "upload_type": "resumable", "caption": caption, "thumb_offset": "\(max(0, coverMs))",
    ], token: login.token, method: "POST"), session)
    // The token goes to this address, so it must be Meta's.
    guard Self.isId(answer.id), let url = URL(string: answer.uri), url.scheme == "https",
          url.host == "rupload.facebook.com", url.user == nil, url.port == nil else {
      throw MediaFailure("Instagram gave no address for the upload.")
    }
    return (answer.id, url)
  }

  private func upload(_ movie: URL, _ size: Int, to address: URL, sent: @escaping @Sendable (Int64) -> Void) async throws {
    var request = URLRequest(url: address)
    request.httpMethod = "POST"
    request.timeoutInterval = 300
    request.setValue("OAuth \(login.token)", forHTTPHeaderField: "Authorization")
    request.setValue("0", forHTTPHeaderField: "offset")
    request.setValue("\(size)", forHTTPHeaderField: "file_size")
    request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
    let (data, response) = try await session.upload(for: request, fromFile: movie, delegate: SendWatcher(sent))
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    struct Answer: Decodable {
      struct Info: Decodable { let retriable: Bool?; let type: String?; let message: String? }
      let success: Bool?
      let debug_info: Info?
    }
    let answer = try? JSONDecoder().decode(Answer.self, from: data)
    if status == 200, answer?.success == true { return }
    if let info = answer?.debug_info {
      throw MetaGraph.Problem(
        failure: MediaFailure("Instagram did not take the video: \((info.message ?? info.type ?? "error \(status)").prefix(300))"),
        temporary: info.retriable == true || status >= 500)
    }
    throw MetaGraph.problem(data, status)
  }

  private struct Status: Decodable { let status_code: String; let status: String? }

  private func status(_ container: String) async throws -> Status {
    try await MetaGraph.read(Status.self,
      MetaGraph.request(container, ["fields": "status_code,status"], token: login.token), session)
  }

  /// True when the Reel is already public.
  private func waitUntilReady(_ container: String) async throws -> Bool {
    for _ in 0..<checks {
      do {
        let now = try await status(container)
        switch now.status_code {
        case "FINISHED": return false
        case "PUBLISHED": return true
        case "ERROR": throw MediaFailure("Instagram could not use the video: \(now.status ?? "no reason given")")
        case "EXPIRED": throw MediaFailure("Instagram waited too long for this video. Publish it again.")
        default: break
        }
      } catch where isTemporary(error) {}
      try await Task.sleep(for: .seconds(checkEvery))
    }
    throw MediaFailure("Instagram is still preparing the video after a long time. Nothing was published. Try again later.")
  }

  private func makePublic(_ container: String) async throws -> String? {
    struct Answer: Decodable { let id: String }
    var attempt = 0
    while true {
      do {
        return try await MetaGraph.read(Answer.self, MetaGraph.request(
          "\(login.id)/media_publish", ["creation_id": container], token: login.token, method: "POST"), session).id
      } catch {
        let notReady = (error as? MetaGraph.Problem)?.notReady == true
        guard notReady || isTemporary(error) else { throw error }
        // The request may have arrived. Instagram knows, and asking again could only confuse.
        if !notReady {
          guard let now = try? await status(container) else {
            throw MediaFailure("The connection broke while publishing. Look at your Instagram profile before you publish again: the Reel may be public.")
          }
          if now.status_code == "PUBLISHED" { return nil }
        }
        guard attempt < waits.count else { throw error }
        try await Task.sleep(for: .seconds(waits[attempt]))
        attempt += 1
      }
    }
  }

  /// The public address of a Reel. Nil when Instagram does not tell it; the Reel is public all the same.
  func link(_ id: String) async -> String? {
    struct Answer: Decodable { let permalink: String? }
    guard Self.isId(id) else { return nil }
    let answer = try? await MetaGraph.read(Answer.self,
      MetaGraph.request(id, ["fields": "permalink"], token: login.token), session)
    return answer?.permalink.flatMap(Self.postURL)
  }
}
