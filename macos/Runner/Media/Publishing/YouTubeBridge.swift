import AppKit
import os

/// Connects the user's YouTube account and uploads the open project. Only the user starts these.
@MainActor
final class YouTubeBridge: @preconcurrency YouTubeApi {
  private unowned let projects: ProjectBridge
  private let google = GoogleConnection()
  private var signIn: Task<Void, Error>?
  private var work: Task<YouTubeUpload, Error>?
  private var thumbnail: Task<Void, Error>?
  private var movie: UploadMovie?
  var uploading: Bool { work != nil }
  private let storage = ProjectStorageService.shared
  private var stage = YouTubeStage.idle
  private let sent = OSAllocatedUnfairLock(initialState: 0.0)

  init(projects: ProjectBridge) { self.projects = projects }

  func youTubeAccount() async throws -> YouTubeAccount {
    let status = try await google.status()
    return YouTubeAccount(hasClient: status.hasClient, connected: status.connected,
      canRead: status.canRead, canEdit: status.canEdit)
  }

  func chooseYouTubeClient() async throws -> YouTubeAccount {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.json]
    panel.allowsMultipleSelection = false
    panel.message = "Choose the JSON file you downloaded from Google Cloud."
    if await panel.begin() == .OK, let url = panel.url {
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 65536 else {
        throw MediaFailure("This is not the file from Google.")
      }
      try await google.use(GoogleClient(file: Data(contentsOf: url)))
    }
    return try await youTubeAccount()
  }

  func connectYouTube() async throws -> YouTubeAccount {
    guard signIn == nil else { throw MediaFailure("Finish the sign-in in your browser.") }
    let task = Task { [google] in
      try await google.connect { url in await MainActor.run { NSWorkspace.shared.open(url) } }
    }
    signIn = task
    defer { signIn = nil }
    do {
      try await task.value
      NSApp.activate(ignoringOtherApps: true)
    } catch is CancellationError {}
    return try await youTubeAccount()
  }

  func cancelYouTubeSignIn() throws { signIn?.cancel() }

  func disconnectYouTube() async throws -> YouTubeAccount {
    guard work == nil, thumbnail == nil else { throw MediaFailure("Wait for the upload, or cancel it first.") }
    try await google.disconnect()
    return try await youTubeAccount()
  }

  func uploadToYouTube(projectId: String, video: YouTubeVideo, options: ExportOptions) async throws -> YouTubeUpload? {
    guard work == nil, thumbnail == nil else { throw MediaFailure("An upload is already running.") }
    let task = Task { try await upload(projectId, video, options) }
    work = task
    defer {
      work = nil
      movie = nil
      stage = .idle
    }
    do { return try await task.value } catch is CancellationError { return nil }
  }

  private func upload(_ id: String, _ video: YouTubeVideo, _ options: ExportOptions) async throws -> YouTubeUpload {
    sent.withLock { $0 = 0 }
    stage = .rendering
    // First, so that what the user does from here on does not change it.
    let source = try await projects.movieForUpload(id)
    movie = source
    // Finds an ended connection before the long part.
    _ = try await google.accessToken()
    // Read now, so that the picture is the one the user saw when pressing Upload.
    let picture = await Task { try await ownThumbnail(id) }.result
    // The folder is emptied first, in case the app was closed during an earlier upload.
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("RECedit-YouTube")
    try? FileManager.default.removeItem(at: folder)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("video.mp4")
    try await source.write(to: file, options: options)
    try Task.checkCancellation()

    stage = .uploading
    let uploader = YouTubeUploader { [google] in try await google.accessToken() }
    let saved = try await uploader.upload(file, details: YouTubeUploader.details(video)) { [sent] fraction in
      sent.withLock { $0 = fraction }
    }
    let (visibility, publishAtMs) = YouTubeUploader.visibility(saved.status)
    var result = YouTubeUpload(
      videoId: saved.id, channel: saved.snippet?.channelTitle, visibility: visibility,
      publishAtMs: publishAtMs, thumbnail: false)
    // From here the video exists. Nothing below may look like a failed or cancelled upload.
    try? await storage.saveYouTubeRecord(.init(
      videoId: saved.id, channel: result.channel, visibility: saved.status?.privacyStatus,
      publishAtMs: publishAtMs, uploadedMs: Int64(Date().timeIntervalSince1970 * 1000)), for: id)
    do {
      if let image = try picture.get() {
        try await uploader.setThumbnail(image, of: saved.id, isNew: true)
        result.thumbnail = true
      }
    } catch is CancellationError {
      result.thumbnailProblem = "The thumbnail was not sent, because you pressed Cancel."
    } catch {
      result.thumbnailProblem = (error as? MediaFailure)?.description ?? error.localizedDescription
    }
    return result
  }

  /// The picture made for this project. Nil when it only has the automatic one.
  private func ownThumbnail(_ id: String) async throws -> YouTubeThumbnail? {
    guard let url = try await storage.projectThumbnailURL(id) else { return nil }
    return try await Task.detached { try YouTubeThumbnail(Data(contentsOf: url)) }.value
  }

  func sendYouTubeThumbnail(projectId: String, videoId: String) async throws -> Bool {
    guard work == nil, thumbnail == nil else { throw MediaFailure("An upload is already running.") }
    let task = Task {
      guard let image = try await ownThumbnail(projectId) else { throw MediaFailure("This project has no thumbnail of its own.") }
      let uploader = YouTubeUploader { [google] in try await google.accessToken() }
      try await uploader.setThumbnail(image, of: videoId, isNew: false)
      if try await storage.youTubeRecord(projectId)?.videoId != videoId {
        try await storage.saveYouTubeRecord(.init(videoId: videoId), for: projectId)
      }
    }
    thumbnail = task
    defer { thumbnail = nil }
    do { try await task.value } catch is CancellationError { return false }
    return true
  }

  func youTubeLink(projectId: String) async throws -> YouTubeLink? {
    guard let record = try await storage.youTubeRecord(projectId), YouTubeUploader.isVideoId(record.videoId) else { return nil }
    let (visibility, _) = YouTubeUploader.visibility(.init(privacyStatus: record.visibility, publishAt: nil))
    return YouTubeLink(videoId: record.videoId, channel: record.channel,
      visibility: record.publishAtMs == nil ? visibility : .scheduled,
      publishAtMs: record.publishAtMs, uploadedMs: record.uploadedMs)
  }

  func setYouTubeLink(projectId: String, videoId: String?) async throws {
    if let videoId, !YouTubeUploader.isVideoId(videoId) { throw MediaFailure("This is not a link to a YouTube video.") }
    try await storage.saveYouTubeRecord(videoId.map { .init(videoId: $0) }, for: projectId)
  }

  func youTubeProgress() throws -> YouTubeProgress {
    guard stage == .rendering else { return YouTubeProgress(stage: stage, fraction: sent.withLock { $0 }) }
    return YouTubeProgress(stage: movie?.waiting == true ? .waiting : .rendering, fraction: movie?.progress ?? 0)
  }

  func cancelYouTubeUpload() throws {
    work?.cancel()
    thumbnail?.cancel()
  }

  /// Ends everything before the app closes, and waits until the temporary movie is gone.
  func stop() async {
    signIn?.cancel()
    thumbnail?.cancel()
    work?.cancel()
    _ = try? await work?.value
  }

  func youTubeChannel() async throws -> YouTubeChannel {
    var channel = try await YouTubeChannelClient { [google] in try await google.accessToken() }.read()
    let projects = await storage.youTubeProjects()
    for index in channel.videos.indices {
      let video = channel.videos[index]
      guard let ids = projects[video.videoId] else { continue }
      channel.videos[index].projectIds = ids
      // The user may have changed the video on YouTube.
      guard let visibility = video.visibility else { continue }
      await storage.updateYouTubeRecords(
        of: video.videoId, visibility: YouTubeUploader.status(visibility), publishAtMs: video.publishAtMs)
    }
    return channel
  }

  func setYouTubePublishTime(videoId: String, publishAtMs: Int64) async throws {
    try await YouTubeChannelClient { [google] in try await google.accessToken() }.reschedule(videoId, to: publishAtMs)
    await storage.updateYouTubeRecords(of: videoId, visibility: "private", publishAtMs: publishAtMs)
  }

  func openYouTubePage(page: YouTubePage, id: String?) throws {
    let address: String
    switch page {
    case .createClient: address = "https://console.cloud.google.com/auth/overview/personal"
    case .enableApi: address = "https://console.cloud.google.com/apis/library/youtube.googleapis.com"
    case .video, .channel:
      // Both kinds of id have the same letters.
      guard let id, YouTubeUploader.isVideoId(id) else {
        throw MediaFailure("This page cannot be opened.")
      }
      address = "https://www.youtube.com/\(page == .video ? "watch?v=" : "channel/")\(id)"
    }
    NSWorkspace.shared.open(URL(string: address)!)
  }
}
