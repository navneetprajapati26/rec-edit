import AppKit
import os

/// Connects the user's Instagram account and publishes the open project. Only the user starts these.
@MainActor
final class InstagramBridge: @preconcurrency InstagramApi {
  private unowned let projects: ProjectBridge
  private let connection = InstagramConnection()
  private let storage = ProjectStorageService.shared
  private var signIn: Task<Void, Error>?
  private var work: Task<InstagramPost, Error>?
  private var movie: UploadMovie?
  var uploading: Bool { work != nil }
  private let now = OSAllocatedUnfairLock(initialState: (stage: InstagramStage.idle, fraction: 0.0))

  init(projects: ProjectBridge) { self.projects = projects }

  func instagramAccount() async throws -> InstagramAccount {
    let status = try await connection.status()
    return InstagramAccount(hasApp: status.hasApp, connected: status.connected, username: status.username)
  }

  func enterInstagramApp() async throws -> InstagramAccount {
    guard work == nil, signIn == nil else { throw MediaFailure("Wait for the upload or sign-in, or cancel it first.") }
    if let app = await AppSecretSheet.ask(title: "Your Meta app",
      text: "Both are in your app at developers.facebook.com, under Settings → Basic. RECedit keeps them in your Mac's Keychain.",
      id: "App ID", secret: "App secret", over: projects.window) {
      try await connection.use(MetaApp(id: app.id, secret: app.secret))
    }
    return try await instagramAccount()
  }

  func connectInstagram() async throws -> InstagramAccount {
    guard signIn == nil else { throw MediaFailure("Finish the sign-in in your browser.") }
    guard work == nil else { throw MediaFailure("Wait for the upload, or cancel it first.") }
    let task = Task { [connection] in
      try await connection.connect(
        open: { url in await MainActor.run { NSWorkspace.shared.open(url) } },
        choose: { [weak self] found in await self?.choose(found) })
    }
    signIn = task
    defer { signIn = nil }
    do {
      try await task.value
      NSApp.activate(ignoringOtherApps: true)
    } catch is CancellationError {}
    return try await instagramAccount()
  }

  private func choose(_ found: [InstagramLogin]) async -> InstagramLogin? {
    let menu = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 300, height: 26))
    menu.addItems(withTitles: found.enumerated().map { "\($0.offset + 1). @\($0.element.username) (\($0.element.page))" })
    let alert = NSAlert()
    alert.messageText = "Which Instagram account?"
    alert.informativeText = "RECedit will publish to this one."
    alert.accessoryView = menu
    alert.addButton(withTitle: "Connect")
    alert.addButton(withTitle: "Cancel")
    NSApp.activate(ignoringOtherApps: true)
    let answer = if let window = projects.window { await alert.beginSheetModal(for: window) } else { alert.runModal() }
    return answer == .alertFirstButtonReturn ? found[menu.indexOfSelectedItem] : nil
  }

  func cancelInstagramSignIn() throws { signIn?.cancel() }

  func disconnectInstagram() async throws -> InstagramAccount {
    guard work == nil else { throw MediaFailure("Wait for the upload, or cancel it first.") }
    try await connection.disconnect()
    return try await instagramAccount()
  }

  func publishToInstagram(projectId: String, reel: InstagramReel, options: ExportOptions) async throws -> InstagramPost? {
    guard work == nil else { throw MediaFailure("An upload is already running.") }
    let task = Task { try await publish(projectId, reel, options) }
    work = task
    defer {
      work = nil
      movie = nil
      now.withLock { $0 = (.idle, 0) }
    }
    do { return try await task.value } catch is CancellationError { return nil }
  }

  private func publish(_ id: String, _ reel: InstagramReel, _ options: ExportOptions) async throws -> InstagramPost {
    now.withLock { $0 = (.rendering, 0) }
    // First, so that what the user does from here on does not change it.
    let source = try await projects.movieForUpload(id)
    movie = source
    // Finds a missing connection before the long part.
    let publisher = InstagramPublisher(login: try await connection.login())
    // The folder is emptied first, in case the app was closed during an earlier upload.
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("RECedit-Instagram")
    try? FileManager.default.removeItem(at: folder)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("reel.mp4")
    try await source.write(to: file, options: options, indexFirst: true)
    try Task.checkCancellation()

    let reelId: String?
    do {
      reelId = try await publisher.publish(file, caption: reel.caption, coverMs: reel.coverMs) { [now] step, fraction in
        let stage: InstagramStage = switch step {
        case .uploading: .uploading
        case .processing: .processing
        case .publishing: .publishing
        }
        now.withLock { $0 = (stage, fraction) }
      }
    } catch let error as InstagramPublisher.SignedOut {
      await connection.ended()
      throw error.failure
    }
    // From here the Reel is public. Nothing below may look like a failed or cancelled upload.
    var record = ProjectStorageService.InstagramRecord(
      username: publisher.login.username, publishedMs: Int64(Date().timeIntervalSince1970 * 1000))
    try? await storage.saveInstagramRecord(record, for: id)
    if let reelId {
      record.url = await Task { await publisher.link(reelId) }.value
      try? await storage.saveInstagramRecord(record, for: id)
    }
    return InstagramPost(url: record.url, username: record.username, publishedMs: record.publishedMs)
  }

  func instagramProgress() throws -> InstagramProgress {
    let (stage, fraction) = now.withLock { $0 }
    guard stage == .rendering else { return InstagramProgress(stage: stage, fraction: fraction) }
    return InstagramProgress(stage: movie?.waiting == true ? .waiting : .rendering, fraction: movie?.progress ?? 0)
  }

  func cancelInstagramUpload() throws { work?.cancel() }

  /// Ends everything before the app closes, and waits until the temporary movie is gone.
  func stop() async {
    signIn?.cancel()
    work?.cancel()
    _ = try? await work?.value
  }

  func instagramPost(projectId: String) async throws -> InstagramPost? {
    guard let record = try await storage.instagramRecord(projectId) else { return nil }
    return InstagramPost(url: record.url.flatMap(InstagramPublisher.postURL), username: record.username,
      publishedMs: record.publishedMs)
  }

  func setInstagramPost(projectId: String, url: String?) async throws {
    guard let url else { return try await storage.saveInstagramRecord(nil, for: projectId) }
    guard let plain = InstagramPublisher.postURL(url) else { throw MediaFailure("This is not a link to a Reel on Instagram.") }
    // A link added after an upload without one belongs to that upload.
    var record = try await storage.instagramRecord(projectId) ?? .init()
    if record.url != nil { record = .init() }
    record.url = plain
    try await storage.saveInstagramRecord(record, for: projectId)
  }

  func openInstagramPage(page: InstagramPage, url: String?) throws {
    let address = switch page {
    case .createPage: "https://www.facebook.com/pages/create"
    case .createApp: "https://developers.facebook.com/apps/creation/"
    case .apps: "https://developers.facebook.com/apps/"
    case .post: url.flatMap(InstagramPublisher.postURL) ?? "https://www.instagram.com/"
    }
    guard NSWorkspace.shared.open(URL(string: address)!) else { throw MediaFailure("Could not open the browser.") }
  }
}
