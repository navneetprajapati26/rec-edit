import AppKit
import FlutterMacOS
import UniformTypeIdentifiers

@MainActor
final class ProjectBridge: @preconcurrency ProjectApi {
  weak var window: NSWindow?
  private let storage = ProjectStorageService.shared
  private let uploads = VisualUploadService()
  private let sampler = FrameSampler()
  func sampleFrames(id: String, editJson: String, source: String, times: [Int64], width: Int64, height: Int64, png: Bool, quality: Double, measure: Bool) async throws -> [FrameSample] {
    guard let editor,editor.project.id == id else { throw MediaFailure("Open the project first.") }
    return try await sampler.sample(editor.project,url:editor.url,editJson:editJson,source:source,times:times,
      width:width,height:height,png:png,quality:quality,measure:measure)
  }
  func previewQuality(height:Int64) async throws { try editor?.setQuality(Int(height)) }
  func exportMetadata() async throws -> String {
    guard let exportedURL else { throw MediaFailure("No completed export.") }
    return try await FrameSampler.metadata(exportedURL)
  }
  private let cache = MediaCache()
  private let lifecycle: EditorLifecycle
  private let mcp: McpLifecycle
  private let registry: FlutterTextureRegistry
  private var editor: EditorSession?
  private var exportedURL: URL?
  private var opening = false

  init(_ registry: FlutterTextureRegistry, messenger: FlutterBinaryMessenger) {
    self.registry = registry
    mcp = McpLifecycle(binaryMessenger: messenger)
    lifecycle = EditorLifecycle(binaryMessenger: messenger)
  }

  private let analysis = AudioAnalysisService()
  private let speech = SpeechAnalysisService()
  func mcpCredential(rotate: Bool) async throws -> String {
    try await Task.detached { try LocalCredential.token(rotate: rotate) }.value
  }
  func analyzeAudio(request: AudioRequest) async throws -> [QuietSection] {
    guard let editor else { throw MediaFailure("Open the project first.") }
    return try await analysis.analyze(request, editor.project, editor.url)
  }
  func analysisProgress(operation: String) throws -> Double { analysis.fraction(operation) }
  func cancelAnalysis(operation: String) throws { analysis.cancel(operation) }
  func analyzeSpeech(request: SpeechRequest) async throws -> SpeechResult {
    guard let editor else { throw MediaFailure("Open the project first.") }
    return try await speech.analyze(request, editor.project, editor.url)
  }
  func speechProgress(operation: String) throws -> Double { speech.fraction(operation) }
  func cancelSpeech(operation: String) throws { speech.cancel(operation) }
  func speechAvailability() async throws -> String { speech.availability() }
  func previewRanges(id: String, editJson: String?) async throws {
    guard let editor, editor.project.id == id else { throw MediaFailure("Project changed.") }
    try await editor.preview(editJson.map { try JSONDecoder().decode(EditState.self,from: Data($0.utf8)) })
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

  func importVisualClip(projectId: String) async throws -> String? {
    guard let editor, editor.project.id == projectId else {
      throw MediaFailure("Open the project first.")
    }
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie]
    panel.allowsMultipleSelection = false
    guard await panel.begin() == .OK, let url = panel.url else { return nil }
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    let clip = try await storage.importVisualClip(projectId, from: url, origin: "imported")
    return try clip.jsonString()
  }

  func beginVisualUpload(projectId: String, mimeType: String, expectedBytes: Int64, label: String?) async throws -> String {
    guard let editor, editor.project.id == projectId else {
      throw MediaFailure("Open the project first.")
    }
    return try await uploads.begin(projectId: projectId, mimeType: mimeType, expectedBytes: expectedBytes, label: label)
  }

  func appendVisualChunk(uploadId: String, offset: Int64, chunk: FlutterStandardTypedData) async throws -> Int64 {
    try await uploads.append(uploadId: uploadId, offset: offset, data: chunk.data)
  }

  func commitVisualUpload(uploadId: String, origin: String, prompt: String?, transcriptRef: String?) async throws -> String {
    guard let editor else {
      throw MediaFailure("Open the project first.")
    }
    let clip = try await uploads.commit(
      uploadId: uploadId,
      origin: origin,
      prompt: prompt,
      transcriptRef: transcriptRef,
      expectedProjectId: editor.project.id
    )
    return try clip.jsonString()
  }

  func abortVisualUpload(uploadId: String) async throws {
    await uploads.abort(uploadId: uploadId)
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

  func updateScript(id: String, scriptText: String) async throws {
    let saved = try await storage.saveScript(id, text: scriptText)
    if editor?.project.id == id {
      editor?.updateScript(saved)
    }
  }

  func saveProject() async throws { try await editor?.flush() }

  func closeProject() async throws {
    guard let editor else { return }
    guard editor.export == nil else { throw MediaFailure("Cancel or finish the export first.") }
    try await editor.flush()
    analysis.cancel()
    speech.cancel()
    await uploads.abortAll(for: editor.project.id)
    editor.close()
    self.editor = nil
    await cache.cancel()
  }

  func allowExit() async -> Bool {
    do {
      try? await mcp.stopServer()
      analysis.cancel()
      speech.cancel()
      guard let editor else { return true }
      await uploads.abortAll(for: editor.project.id)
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
    guard let editor, !editor.previewing, editor.export == nil else { throw MediaFailure("Editor unavailable or already exporting.") }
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
      var project = editor.project
      var timeline = editor.timeline
      if let json=options.rangeJson {
        project.edit.ranges=try JSONDecoder().decode([[Int64]].self,from:Data(json.utf8))
        timeline=try await EditComposition.make(project,editor.url)
      }
      try await job.write(timeline,edit: project.edit,options: options,to: destination)
    } catch is CancellationError { return nil }
    exportedURL = destination
    try await storage.save(editor.project.id,edit: editor.project.edit,exported: destination)
    return destination.path
  }
  func cancelExport() async { editor?.export?.cancel() }
}
