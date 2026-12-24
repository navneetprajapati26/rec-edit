import AppKit
import FlutterMacOS
import UniformTypeIdentifiers

@MainActor
final class ProjectBridge: @preconcurrency ProjectApi {
  weak var window: NSWindow?
  private let storage = ProjectStorageService.shared
  private let cache = MediaCache()
  private let lifecycle: EditorLifecycle
  private let registry: FlutterTextureRegistry
  private var editor: EditorSession?
  private var exportedURL: URL?
  private var opening = false

  init(_ registry: FlutterTextureRegistry, messenger: FlutterBinaryMessenger) {
    self.registry = registry
    lifecycle = EditorLifecycle(binaryMessenger: messenger)
  }

  func projects() async throws -> [String] { try await storage.list() }

  func manage(id: String, action: LibraryAction, name: String) async throws -> String {
    if editor?.project.id == id && action != .rename && action != .reveal {
      throw MediaFailure("Close this project first.")
    }
    let result = try await storage.manage(id,action: action,name: name)
    if action == .reveal { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: result)]) }
    return result
  }

  func importMovie() async throws -> String? {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.quickTimeMovie,.mpeg4Movie]
    panel.allowsMultipleSelection = false
    guard await panel.begin() == .OK, let url = panel.url else { return nil }
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    if url.pathExtension.lowercased() == "mp4" {
      let path = url.resolvingSymlinksInPath().path
      var protected = Set(UserDefaults.standard.stringArray(forKey: "sourcePaths") ?? [])
      protected.insert(path)
      UserDefaults.standard.set(Array(protected),forKey: "sourcePaths")
    }
    return try await storage.add(url).id
  }

  func backgroundPath(id: String) async throws -> String {
    guard UUID(uuidString: id) != nil else { throw MediaFailure("Invalid background reference.") }
    return BackgroundAsset.url(id).path
  }

  func chooseBackground() async throws -> String? {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.image]
    guard await panel.begin() == .OK, let url = panel.url else { return nil }
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    return try await storage.addBackground(url)
  }

  func storage(action: FolderAction) async throws -> String {
    switch action {
    case .choose:
      let panel = NSOpenPanel()
      panel.canChooseDirectories = true
      panel.canChooseFiles = false
      panel.canCreateDirectories = true
      panel.prompt = "Use for new projects"
      if await panel.begin() == .OK, let url = panel.url { try await storage.select(url) }
    case .useDefault: try await storage.select(nil)
    case .reveal: NSWorkspace.shared.open(try await storage.activeRoot())
    case .inspect: break
    }
    return try await storage.info()
  }

  func preferences() -> String { UserDefaults.standard.string(forKey: "studioPreferences") ?? "{}" }
  func setPreferences(json: String) throws {
    _ = try JSONSerialization.jsonObject(with: Data(json.utf8))
    UserDefaults.standard.set(json,forKey: "studioPreferences")
  }

  func openProject(id: String) async throws -> String {
    guard !opening, editor == nil else { throw MediaFailure("Close the current edit before opening another.") }
    opening = true
    defer { opening = false }
    let (project,url) = try await storage.load(id)
    guard project.status == "ready" else { throw MediaFailure("Use Recover before opening this recording.") }
    let timeline = try await EditComposition.make(project,url)
    let session = EditorSession(project,url: url,timeline: timeline,registry: registry)
    editor = session
    return "{\"texture\":\(session.texture.id),\"project\":\(try project.jsonString())}"
  }

  func updateEdit(id: String,editJson: String,revision: Int64) async throws {
    guard let editor, editor.project.id == id else { throw MediaFailure("Project changed.") }
    try await editor.apply(JSONDecoder().decode(EditState.self,from: Data(editJson.utf8)),number: revision)
  }

  func saveProject() async throws { try await editor?.flush() }

  func closeProject() async throws {
    guard let editor else { return }
    guard editor.export == nil else { throw MediaFailure("Cancel or finish the export first.") }
    try await editor.flush()
    editor.close()
    self.editor = nil
    await cache.cancel()
  }

  func allowExit() async -> Bool {
    do {
      guard let editor else { return true }
      editor.export?.cancel()
      try await lifecycle.flushEdits()
      try await editor.flush()
      return true
    } catch {
      let alert = NSAlert(error: error)
      alert.informativeText = "Saving failed. Reconnect storage and save again before quitting."
      alert.runModal()
      return false
    }
  }

  @objc private func minimizeAfterExit(_ notification: Notification) {
    NotificationCenter.default.removeObserver(self, name: NSWindow.didExitFullScreenNotification, object: window)
    window?.miniaturize(nil)
  }

  func editorCommand(action: EditorAction,value: Double) async throws {
    switch action {
    case .minimize:
      guard let window else { throw MediaFailure("FrameCast window unavailable.") }
      if window.styleMask.contains(.fullScreen) {
        NotificationCenter.default.addObserver(self, selector: #selector(minimizeAfterExit),
          name: NSWindow.didExitFullScreenNotification, object: window)
        window.toggleFullScreen(nil)
      } else {
        window.miniaturize(nil)
      }
    case .fullscreen: window?.toggleFullScreen(nil)
    case .reveal: if let editor { NSWorkspace.shared.activateFileViewerSelecting([editor.url]) }
    case .openExport: if let exportedURL { NSWorkspace.shared.open(exportedURL) }
    case .revealExport: if let exportedURL { NSWorkspace.shared.activateFileViewerSelecting([exportedURL]) }
    default: editor?.command(action,value)
    }
  }

  func editorStatus() async throws -> String { try editor?.status() ?? "{}" }
  func thumbnail(id: String,timeMs: Int64,generation: Int64) async throws -> String {
    try await cache.thumbnail(id,time: timeMs,token: Int(generation),timeline: editor?.timeline,project: editor?.project)
  }
  func waveform(id: String) async throws -> [Double] { try await cache.waveform(id) }

  func exportMovie(options: ExportOptions, name: String) async throws -> String? {
    guard let editor, editor.export == nil else { throw MediaFailure("Editor unavailable or already exporting.") }
    editor.player.pause()
    try await editor.flush()
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.mpeg4Movie]
    panel.nameFieldStringValue = name + ".mp4"
    guard await panel.begin() == .OK, let destination = panel.url else { return nil }
    guard !(UserDefaults.standard.stringArray(forKey: "sourcePaths") ?? []).contains(destination.resolvingSymlinksInPath().path) else {
      throw MediaFailure("Choose a new filename. This is an imported original.")
    }
    try await storage.protect(destination)
    let job = MovieExport()
    editor.export = job
    defer { editor.export = nil }
    do {
      try await job.write(editor.timeline,edit: editor.project.edit,options: options,to: destination)
    } catch is CancellationError { return nil }
    exportedURL = destination
    try await storage.save(editor.project.id,edit: editor.project.edit,exported: destination)
    return destination.path
  }
  func cancelExport() async { editor?.export?.cancel() }
}
