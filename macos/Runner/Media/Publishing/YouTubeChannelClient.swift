import Foundation

/// Reads the user's own channel and its newest videos, and moves the time of a scheduled one.
struct YouTubeChannelClient {
  /// YouTube gives at most 50 videos in one answer.
  static let videoLimit = 50
  var session: URLSession = .publishing
  let token: @Sendable () async throws -> String

  private struct List<Item: Decodable>: Decodable { let items: [Item]? }

  private struct Channel: Decodable {
    struct Snippet: Decodable { let title: String?; let customUrl: String? }
    struct Statistics: Decodable {
      let subscriberCount: String?
      let hiddenSubscriberCount: Bool?
      let viewCount: String?
      let videoCount: String?
    }
    struct Content: Decodable {
      struct Playlists: Decodable { let uploads: String? }
      let relatedPlaylists: Playlists?
    }
    let id: String
    let snippet: Snippet?
    let statistics: Statistics?
    let contentDetails: Content?
  }

  private struct Entry: Decodable {
    struct Content: Decodable { let videoId: String? }
    let contentDetails: Content?
  }

  private struct Video: Decodable {
    struct Snippet: Decodable { let title: String?; let publishedAt: String? }
    struct Statistics: Decodable { let viewCount: String? }
    let id: String
    let snippet: Snippet?
    let status: YouTubeUploader.Video.Status?
    let statistics: Statistics?
  }

  func read() async throws -> YouTubeChannel {
    let channels: List<Channel> = try await get(
      "channels", ["part": "snippet,statistics,contentDetails", "mine": "true"])
    guard let channel = channels.items?.first else {
      throw MediaFailure("This Google account has no YouTube channel. Create one on youtube.com.")
    }
    let numbers = channel.statistics
    return YouTubeChannel(
      id: channel.id,
      title: channel.snippet?.title ?? "",
      handle: channel.snippet?.customUrl,
      subscribers: numbers?.hiddenSubscriberCount == true ? nil : numbers?.subscriberCount.flatMap { Int64($0) },
      views: numbers?.viewCount.flatMap { Int64($0) } ?? 0,
      videoCount: numbers?.videoCount.flatMap { Int64($0) } ?? 0,
      videos: try await videos(in: channel.contentDetails?.relatedPlaylists?.uploads))
  }

  private func videos(in playlist: String?) async throws -> [YouTubeChannelVideo] {
    guard let playlist else { return [] }
    let entries: List<Entry>
    do {
      entries = try await get("playlistItems", [
        "part": "contentDetails", "playlistId": playlist, "maxResults": "\(Self.videoLimit)",
      ])
    } catch is NotFound {
      // A channel without videos can have no list yet.
      return []
    }
    let ids = (entries.items ?? []).compactMap { $0.contentDetails?.videoId }
    guard !ids.isEmpty else { return [] }
    let videos: List<Video> = try await get("videos", [
      "part": "snippet,status,statistics", "id": ids.joined(separator: ","),
    ])
    return (videos.items ?? []).map { video in
      let (visibility, publishAtMs) = YouTubeUploader.visibility(video.status)
      return YouTubeChannelVideo(
        videoId: video.id, title: video.snippet?.title ?? "", visibility: visibility,
        publishAtMs: publishAtMs, publishedMs: YouTubeUploader.milliseconds(video.snippet?.publishedAt),
        views: video.statistics?.viewCount.flatMap { Int64($0) } ?? 0, projectIds: [])
    }
  }

  private struct NotFound: Error {}

  /// Sets a new time for a scheduled video. YouTube resets what is left out of a change, so the rest is
  /// read first and sent back as it is.
  func reschedule(_ videoId: String, to publishAtMs: Int64) async throws {
    guard YouTubeUploader.isVideoId(videoId) else { throw MediaFailure("This is not a YouTube video.") }
    do {
      let data = try await send("videos", ["part": "status", "id": videoId], for: .video)
      let answer = try JSONSerialization.jsonObject(with: data) as? [String: Any]
      guard let old = (answer?["items"] as? [[String: Any]])?.first?["status"] as? [String: Any] else { throw NotFound() }
      guard old["privacyStatus"] as? String == "private", old["publishAt"] is String else {
        throw MediaFailure("This video is not scheduled any more. Refresh the page.")
      }
      let time = Date(timeIntervalSince1970: Double(publishAtMs) / 1000)
      // YouTube would publish at once.
      guard time > Date() else { throw MediaFailure("Choose a time in the future.") }
      let kept = ["license", "embeddable", "publicStatsViewable", "selfDeclaredMadeForKids", "containsSyntheticMedia"]
      var status = old.filter { kept.contains($0.key) }
      status["privacyStatus"] = "private"
      status["publishAt"] = ISO8601DateFormatter().string(from: time)
      let body = try JSONSerialization.data(withJSONObject: ["id": videoId, "status": status])
      _ = try await send("videos", ["part": "status"], body: body, for: .video)
    } catch is NotFound {
      throw MediaFailure("This video is not on your channel any more. Refresh the page.")
    }
  }

  private func get<Answer: Decodable>(_ list: String, _ fields: [String: String]) async throws -> Answer {
    try JSONDecoder().decode(Answer.self, from: await send(list, fields, for: .channel))
  }

  private func send(
    _ list: String, _ fields: [String: String], body: Data? = nil, for asked: YouTubeUploader.Request
  ) async throws -> Data {
    var address = URLComponents(string: "https://www.googleapis.com/youtube/v3/\(list)")!
    address.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
    var request = URLRequest(url: address.url!)
    request.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
    if let body {
      request.httpMethod = "PUT"
      request.httpBody = body
      request.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
    }
    let data: Data, response: URLResponse
    do {
      (data, response) = try await session.data(for: request)
    } catch is URLError {
      throw MediaFailure("YouTube could not be reached. Check your connection and try again.")
    }
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    if status == 200 { return data }
    if status == 404 { throw NotFound() }
    throw YouTubeUploader.problem(data, status, for: asked) as? MediaFailure
      ?? MediaFailure("YouTube does not answer at the moment. Try again later.")
  }
}
