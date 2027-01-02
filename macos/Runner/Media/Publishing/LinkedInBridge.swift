import AppKit
import os

/// Connects the user's LinkedIn profile and posts the open project. Only the user starts these.
@MainActor
final class LinkedInBridge: @preconcurrency LinkedInApi {
  private unowned let projects: ProjectBridge
  private let connection = LinkedInConnection()
  private let storage = ProjectStorageService.shared
  private var signIn: Task<Void, Error>?
  private var work: Task<LinkedInPost, Error>?
  private var movie: UploadMovie?
  var uploading: Bool { work != nil }
  private let now = OSAllocatedUnfairLock(initialState: (stage: LinkedInStage.idle, fraction: 0.0))

  init(projects: ProjectBridge) { self.projects = projects }

  func linkedInAccount() async throws -> LinkedInAccount {
    let status = try await connection.status()
    return LinkedInAccount(hasApp: status.hasApp, connected: status.connected, name: status.name, expiresMs: status.expiresMs)
  }

  func enterLinkedInApp() async throws -> LinkedInAccount {
    guard work == nil, signIn == nil else { throw MediaFailure("Wait for the upload or sign-in, or cancel it first.") }
    if let app = await AppSecretSheet.ask(title: "Your LinkedIn app",
      text: "Both are on the Auth page of your app at linkedin.com/developers. RECedit keeps them in your Mac's Keychain.",
      id: "Client ID", secret: "Client Secret", over: projects.window) {
      try await connection.use(LinkedInApp(id: app.id, secret: app.secret))
    }
    return try await linkedInAccount()
  }

  func connectLinkedIn() async throws -> LinkedInAccount {
    guard signIn == nil else { throw MediaFailure("Finish the sign-in in your browser.") }
    guard work == nil else { throw MediaFailure("Wait for the upload, or cancel it first.") }
    let task = Task { [connection] in
      try await connection.connect { url in await MainActor.run { NSWorkspace.shared.open(url) } }
    }
    signIn = task
    defer { signIn = nil }
    do {
      try await task.value
      NSApp.activate(ignoringOtherApps: true)
    } catch is CancellationError {}
    return try await linkedInAccount()
  }

  func cancelLinkedInSignIn() throws { signIn?.cancel() }

  func disconnectLinkedIn() async throws -> LinkedInAccount {
    guard work == nil else { throw MediaFailure("Wait for the upload, or cancel it first.") }
    try await connection.disconnect()
    return try await linkedInAccount()
  }

  func postToLinkedIn(projectId: String, draft: LinkedInDraft, options: ExportOptions) async throws -> LinkedInPost? {
    guard work == nil else { throw MediaFailure("An upload is already running.") }
    let task = Task { try await publish(projectId, draft, options) }
    work = task
    defer {
      work = nil
      movie = nil
      now.withLock { $0 = (.idle, 0) }
    }
    do { return try await task.value } catch is CancellationError { return nil }
  }

  private func publish(_ id: String, _ draft: LinkedInDraft, _ options: ExportOptions) async throws -> LinkedInPost {
    now.withLock { $0 = (.rendering, 0) }
    // First, so that what the user does from here on does not change it.
    let source = try await projects.movieForUpload(id)
    movie = source
    // Finds a missing or ended connection before the long part.
    let publisher = LinkedInPublisher(login: try await connection.login())
    var problem: String?
    var picture: Data?
    do {
      if let url = try await storage.projectThumbnailURL(id) {
        picture = try await Task.detached { try YouTubeThumbnail(Data(contentsOf: url)).data }.value
      }
    } catch { problem = (error as? MediaFailure)?.description ?? error.localizedDescription }
    // The folder is emptied first, in case the app was closed during an earlier upload.
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("RECedit-LinkedIn")
    try? FileManager.default.removeItem(at: folder)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("video.mp4")
    try await source.write(to: file, options: options, indexFirst: true)
    try Task.checkCancellation()

    let sent: (url: String?, thumbnailProblem: String?)
    do {
      sent = try await publisher.publish(file,
        .init(title: draft.title, text: draft.text, connectionsOnly: draft.audience == .connections),
        thumbnail: picture) { [now] step, fraction in
        let stage: LinkedInStage = switch step {
        case .uploading: .uploading
        case .processing: .processing
        case .publishing: .publishing
        }
        now.withLock { $0 = (stage, fraction) }
      }
    } catch let error as LinkedInPublisher.SignedOut {
      await connection.ended()
      throw error.failure
    }
    // From here the post is on LinkedIn. Nothing below may look like a failed or cancelled upload.
    let record = ProjectStorageService.LinkedInRecord(
      url: sent.url, name: publisher.login.name, publishedMs: Int64(Date().timeIntervalSince1970 * 1000))
    try? await storage.saveLinkedInRecord(record, for: id)
    return LinkedInPost(url: record.url, name: record.name, publishedMs: record.publishedMs,
      thumbnailProblem: problem ?? sent.thumbnailProblem)
  }

  func linkedInProgress() throws -> LinkedInProgress {
    let (stage, fraction) = now.withLock { $0 }
    guard stage == .rendering else { return LinkedInProgress(stage: stage, fraction: fraction) }
    return LinkedInProgress(stage: movie?.waiting == true ? .waiting : .rendering, fraction: movie?.progress ?? 0)
  }

  func cancelLinkedInUpload() throws { work?.cancel() }

  /// Ends everything before the app closes, and waits until the temporary movie is gone.
  func stop() async {
    signIn?.cancel()
    work?.cancel()
    _ = try? await work?.value
  }

  func linkedInPost(projectId: String) async throws -> LinkedInPost? {
    guard let record = try await storage.linkedInRecord(projectId) else { return nil }
    return LinkedInPost(url: record.url.flatMap(LinkedInPublisher.postURL), name: record.name, publishedMs: record.publishedMs)
  }

  func setLinkedInPost(projectId: String, url: String?) async throws {
    guard let url else { return try await storage.saveLinkedInRecord(nil, for: projectId) }
    guard let plain = LinkedInPublisher.postURL(url) else { throw MediaFailure("This is not a link to a post on LinkedIn.") }
    // A link added after an upload without one belongs to that upload.
    var record = try await storage.linkedInRecord(projectId) ?? .init()
    if record.url != nil { record = .init() }
    record.url = plain
    try await storage.saveLinkedInRecord(record, for: projectId)
  }

  func openLinkedInPage(page: LinkedInPage, url: String?) throws {
    let address = switch page {
    case .createPage: "https://www.linkedin.com/company/setup/new/"
    case .createApp: "https://www.linkedin.com/developers/apps/new"
    case .apps: "https://www.linkedin.com/developers/apps"
    case .post: url.flatMap(LinkedInPublisher.postURL) ?? "https://www.linkedin.com/"
    }
    guard NSWorkspace.shared.open(URL(string: address)!) else { throw MediaFailure("Could not open the browser.") }
  }
}
