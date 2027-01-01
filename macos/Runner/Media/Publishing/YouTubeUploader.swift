import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Sends one movie to YouTube in parts, and continues after a lost connection.
struct YouTubeUploader {
  struct Video: Decodable, Equatable {
    struct Snippet: Decodable, Equatable { let channelTitle: String? }
    struct Status: Decodable, Equatable {
      let privacyStatus: String?
      let publishAt: String?
    }
    let id: String
    let snippet: Snippet?
    let status: Status?
  }

  static let start = URL(string:
    "https://www.googleapis.com/upload/youtube/v3/videos?uploadType=resumable&part=snippet,status")!

  var session: URLSession = .publishing
  /// YouTube wants multiples of 256 KB.
  var partSize = 16 * 1024 * 1024
  /// Seconds to wait before each new attempt after a failure.
  var waits: [Double] = [1, 3, 8, 20, 45]
  let token: @Sendable () async throws -> String

  static func details(_ video: YouTubeVideo) throws -> Data {
    var status: [String: Any] = ["privacyStatus": Self.status(video.visibility), "selfDeclaredMadeForKids": video.madeForKids]
    if video.visibility == .scheduled {
      guard let time = video.publishAtMs else { throw MediaFailure("Choose when the video becomes public.") }
      status["publishAt"] = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: Double(time) / 1000))
    }
    return try JSONSerialization.data(withJSONObject: [
      "snippet": ["title": video.title, "description": video.about, "tags": video.tags],
      "status": status,
    ])
  }

  func upload(_ file: URL, details: Data, progress: @escaping @Sendable (Double) -> Void) async throws -> Video {
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    let total = try handle.seekToEnd()
    guard total > 0 else { throw MediaFailure("The rendered video is empty.") }
    let address = try await begin(details, size: total)

    var offset: UInt64 = 0
    var failures = 0
    /// After a failure YouTube is asked how much arrived. That also finds a finished upload
    /// whose answer got lost, so it is never sent twice.
    var unsure = false
    while true {
      try Task.checkCancellation()
      do {
        var request = URLRequest(url: address)
        request.httpMethod = "PUT"
        request.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        var part = Data()
        if unsure {
          request.setValue("bytes */\(total)", forHTTPHeaderField: "Content-Range")
        } else {
          try handle.seek(toOffset: offset)
          part = try handle.read(upToCount: partSize) ?? Data()
          guard !part.isEmpty else { throw MediaFailure("The rendered video could not be read.") }
          request.setValue("bytes \(offset)-\(offset + UInt64(part.count) - 1)/\(total)",
            forHTTPHeaderField: "Content-Range")
        }
        let base = offset
        let watcher = SendWatcher { progress(min(1, Double(base + UInt64($0)) / Double(total))) }
        let (data, response) = try await send(request, part, watcher)
        switch response.statusCode {
        case 200, 201:
          progress(1)
          return try JSONDecoder().decode(Video.self, from: data)
        case 308:
          let next = Self.received(response)
          guard next < total else { throw Interrupted() }
          if next > offset { failures = 0 } else if !unsure { throw Interrupted() }
          offset = next
          unsure = false
        case 404, 410:
          throw MediaFailure("YouTube closed this upload. Start it again.")
        default:
          throw Self.problem(data, response.statusCode)
        }
      } catch let error where Self.isTemporary(error) {
        guard failures < waits.count else {
          throw MediaFailure("The connection to YouTube was lost. Check your internet and upload again.")
        }
        try await Task.sleep(for: .seconds(waits[failures]))
        failures += 1
        unsure = true
      }
    }
  }

  /// Nothing exists on YouTube yet, so this step can simply be repeated.
  private func begin(_ details: Data, size: UInt64) async throws -> URL {
    var failures = 0
    while true {
      do {
        var request = URLRequest(url: Self.start)
        request.httpMethod = "POST"
        request.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        request.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue("video/mp4", forHTTPHeaderField: "X-Upload-Content-Type")
        request.setValue("\(size)", forHTTPHeaderField: "X-Upload-Content-Length")
        let (data, response) = try await send(request, details, nil)
        guard response.statusCode == 200 else { throw Self.problem(data, response.statusCode) }
        guard let text = response.value(forHTTPHeaderField: "Location"), let url = URL(string: text),
              url.scheme == "https", let host = url.host, host.hasSuffix(".googleapis.com") else {
          throw MediaFailure("YouTube did not accept the upload. Try again.")
        }
        return url
      } catch let error where Self.isTemporary(error) {
        guard failures < waits.count else {
          throw MediaFailure("YouTube could not be reached. Check your internet and upload again.")
        }
        try await Task.sleep(for: .seconds(waits[failures]))
        failures += 1
      }
    }
  }

  /// Replaces the thumbnail of a video. [isNew] allows for a video that YouTube has not listed yet.
  func setThumbnail(_ image: YouTubeThumbnail, of videoId: String, isNew: Bool) async throws {
    guard Self.isVideoId(videoId) else { throw MediaFailure("This is not a YouTube video.") }
    var address = URLComponents(string: "https://www.googleapis.com/upload/youtube/v3/thumbnails/set")!
    address.queryItems = [.init(name: "videoId", value: videoId), .init(name: "uploadType", value: "media")]
    let waits = waits.prefix(3)
    var failures = 0
    while true {
      do {
        var request = URLRequest(url: address.url!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        request.setValue(image.type, forHTTPHeaderField: "Content-Type")
        let (data, response) = try await send(request, image.data, nil)
        if response.statusCode == 200 { return }
        if response.statusCode == 404, isNew, failures < waits.count { throw Interrupted() }
        throw Self.problem(data, response.statusCode, for: .thumbnail)
      } catch let error where Self.isTemporary(error) {
        guard failures < waits.count else {
          throw MediaFailure("YouTube could not be reached to set the thumbnail. Try again later.")
        }
        try await Task.sleep(for: .seconds(waits[failures]))
        failures += 1
      }
    }
  }

  /// The app's word in YouTube's.
  static func status(_ visibility: YouTubeVisibility) -> String {
    switch visibility {
    case .onlyMe, .scheduled: "private"
    case .unlisted: "unlisted"
    case .everyone: "public"
    }
  }

  /// What YouTube saved, in the app's words.
  static func visibility(_ status: Video.Status?) -> (YouTubeVisibility?, publishAtMs: Int64?) {
    switch status?.privacyStatus {
    case "private":
      guard let text = status?.publishAt else { return (.onlyMe, nil) }
      return (.scheduled, milliseconds(text))
    case "unlisted": return (.unlisted, nil)
    case "public": return (.everyone, nil)
    default: return (nil, nil)
    }
  }

  static func milliseconds(_ text: String?) -> Int64? {
    guard let text else { return nil }
    let parser = ISO8601DateFormatter()
    var date = parser.date(from: text)
    if date == nil {
      parser.formatOptions.insert(.withFractionalSeconds)
      date = parser.date(from: text)
    }
    return date.map { Int64($0.timeIntervalSince1970 * 1000) }
  }

  static func isVideoId(_ text: String) -> Bool {
    (1...64).contains(text.count)
      && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
  }

  private func send(_ request: URLRequest, _ body: Data, _ watcher: SendWatcher?) async throws -> (Data, HTTPURLResponse) {
    do {
      let (data, response) = try await session.upload(for: request, from: body, delegate: watcher)
      guard let response = response as? HTTPURLResponse else { throw Interrupted() }
      return (data, response)
    } catch let error as URLError where error.code == .cancelled {
      throw CancellationError()
    }
  }

  private struct Interrupted: Error {}

  private static func isTemporary(_ error: Error) -> Bool { error is URLError || error is Interrupted }

  /// "bytes=0-524287" means that 524288 bytes arrived. Without the header nothing did.
  static func received(_ response: HTTPURLResponse) -> UInt64 {
    guard let last = response.value(forHTTPHeaderField: "Range")?.split(separator: "-").last,
          let end = UInt64(last) else { return 0 }
    return end + 1
  }

  enum Request: String { case upload, thumbnail, channel, video }

  static func problem(_ data: Data, _ status: Int, for asked: Request = .upload) -> Error {
    struct Answer: Decodable {
      struct Reason: Decodable { let reason: String? }
      struct Problem: Decodable {
        let message: String?
        let errors: [Reason]?
        let details: [Reason]?
      }
      let error: Problem
    }
    if asked == .thumbnail, status == 429 {
      return MediaFailure("YouTube accepts no more thumbnails for now. Try again later.")
    }
    if status >= 500 || status == 429 { return Interrupted() }
    let problem = (try? JSONDecoder().decode(Answer.self, from: data))?.error
    let reasons = Set(((problem?.errors ?? []) + (problem?.details ?? [])).compactMap(\.reason))
    if !reasons.isDisjoint(with: ["accessNotConfigured", "SERVICE_DISABLED"]) {
      return MediaFailure("YouTube Data API v3 is off in your Google Cloud project. Enable it, wait a few minutes and try again.")
    }
    if !reasons.isDisjoint(with: ["quotaExceeded", "dailyLimitExceeded", "rateLimitExceeded"]) {
      return MediaFailure("Your Google Cloud project has reached YouTube's limit for today. Try again tomorrow.")
    }
    if reasons.contains("uploadLimitExceeded") {
      return MediaFailure("YouTube accepts no more uploads from this channel for now. Try again tomorrow.")
    }
    if reasons.contains("youtubeSignupRequired") {
      return MediaFailure("This Google account has no YouTube channel. Create one on youtube.com, then upload again.")
    }
    if status == 401 { return MediaFailure("Google did not accept the connection. Disconnect YouTube and connect again.") }
    if asked == .channel || asked == .video {
      if !reasons.isDisjoint(with: ["insufficientPermissions", "ACCESS_TOKEN_SCOPE_INSUFFICIENT"]) {
        return MediaFailure("RECedit may not do this yet. Connect YouTube again and tick every box.")
      }
      return MediaFailure("YouTube did not \(asked == .channel ? "show" : "change") the \(asked.rawValue): \(problem?.message ?? "error \(status)")")
    }
    if asked == .thumbnail, status == 404 {
      return MediaFailure("YouTube did not find this video on your channel. Check the link.")
    }
    if asked == .thumbnail, status == 403 {
      return MediaFailure("YouTube does not allow this thumbnail. The video must be on your channel, and the channel needs a verified phone number: youtube.com/verify")
    }
    return MediaFailure("YouTube refused the \(asked.rawValue): \(problem?.message ?? "error \(status)")")
  }
}

/// A picture in a format that YouTube accepts. Projects may also have WebP.
struct YouTubeThumbnail: Equatable {
  let data: Data
  let type: String

  init(_ file: Data) throws {
    if file.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
      (data, type) = (file, "image/png")
      return
    }
    if file.starts(with: [0xFF, 0xD8, 0xFF]) {
      (data, type) = (file, "image/jpeg")
      return
    }
    guard let source = CGImageSourceCreateWithData(file as CFData, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
      throw MediaFailure("The thumbnail could not be read.")
    }
    // PNG loses nothing. JPEG is only for a picture that would be larger than YouTube takes.
    let png = try Self.encode(image, as: .png)
    (data, type) = png.count <= Self.limit
      ? (png, "image/png") : (try Self.encode(image, as: .jpeg), "image/jpeg")
  }

  private static let limit = 50 * 1024 * 1024

  private static func encode(_ image: CGImage, as format: UTType) throws -> Data {
    let data = NSMutableData()
    guard let target = CGImageDestinationCreateWithData(data, format.identifier as CFString, 1, nil) else {
      throw MediaFailure("The thumbnail could not be converted.")
    }
    CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
    guard CGImageDestinationFinalize(target) else { throw MediaFailure("The thumbnail could not be converted.") }
    return data as Data
  }
}

private final class SendWatcher: NSObject, URLSessionTaskDelegate {
  private let sent: @Sendable (Int64) -> Void
  init(_ sent: @escaping @Sendable (Int64) -> Void) { self.sent = sent }

  func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                  totalBytesSent: Int64, totalBytesExpectedToSend: Int64) { sent(totalBytesSent) }

  /// A part's own delegate comes before the session's, so redirects are refused here too.
  func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                  newRequest request: URLRequest) async -> URLRequest? { nil }
}
