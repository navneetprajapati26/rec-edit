import AppKit
import FlutterMacOS
import UniformTypeIdentifiers

@MainActor
final class ProjectBridge: @preconcurrency ProjectApi {
  weak var window: NSWindow?
  weak var youTube: YouTubeBridge?
  weak var instagram: InstagramBridge?
  weak var linkedIn: LinkedInBridge?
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
    return try await FrameSampler.metadata(exportedURL, loudness: exportedLoudness)
  }
  private let cache = MediaCache()
  private let lifecycle: EditorLifecycle
  private let mcp: McpLifecycle
  private let registry: FlutterTextureRegistry
  private var editor: EditorSession?
  private var assetPreview: AssetPreviewSession?
  private var exportedURL: URL?
  private var exportedLoudness: (result: Double, source: Double)?
  /// Keeps the last export readable when it is in the approved export folder.
  private var exportedFolder: FolderAccess?
  private let folders = MediaFolderStore()
  private let voice = VoiceService()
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
    return try await analysis.analyze(request, editor.project, editor.url, folder: editor.folder)
  }
  func analysisProgress(operation: String) throws -> Double { analysis.fraction(operation) }
  func cancelAnalysis(operation: String) throws { analysis.cancel(operation) }
  func analyzeSpeech(request: SpeechRequest) async throws -> SpeechResult {
    guard let editor else { throw MediaFailure("Open the project first.") }
    return try await speech.analyze(request, editor.project, editor.url, folder: editor.folder)
  }
  func speechProgress(operation: String) throws -> Double { speech.fraction(operation) }
  func cancelSpeech(operation: String) throws { speech.cancel(operation) }
  func speechAvailability() async throws -> String { await speech.currentAvailability() }
  func previewRanges(id: String, editJson: String?) async throws {
    guard let editor, editor.project.id == id else { throw MediaFailure("Project changed.") }
    try await editor.preview(payload: editJson.map { try EditPayload.decode($0) })
  }

  func projects() async throws -> [String] { try await storage.list() }

  func manage(id: String, action: LibraryAction, name: String) async throws -> String {
    if editor?.project.id == id && action != .rename && action != .reveal {
      throw MediaFailure("Close this project first.")
    }
    if UploadMovie.isBeingMade(id) && action != .rename && action != .reveal {
      throw MediaFailure("The video of this project is being made for an upload. Wait for it, or cancel the upload.")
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
    let (project, url) = try await storage.load(id)
    guard project.status == "ready" else { throw MediaFailure("Use Recover before opening this recording.") }
    let folder = project.media.isEmpty ? url : url.deletingLastPathComponent().deletingLastPathComponent()
    let timeline = try await EditComposition.make(project, url, projectFolder: folder)
    let session = EditorSession(project, url: url, timeline: timeline, registry: registry, projectFolder: folder)
    editor = session
    return "{\"texture\":\(session.texture.id),\"project\":\(try project.jsonString())}"
  }

  func updateEdit(id: String, editJson: String, revision: Int64) async throws {
    guard let editor, editor.project.id == id else { throw MediaFailure("Project changed.") }
    try await editor.apply(EditPayload.decode(editJson), number: revision)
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
    assetPreview?.close()
    assetPreview = nil
    editor.close()
    self.editor = nil
    await cache.cancel()
  }

  /// An upload that stops in the middle is lost, so the user decides.
  private func stopsUploads() async -> Bool {
    guard youTube?.uploading == true || instagram?.uploading == true || linkedIn?.uploading == true else { return true }
    let alert = NSAlert()
    alert.messageText = "A video is still uploading"
    alert.informativeText = "Quitting stops the upload. Videos that are already online stay there."
    alert.addButton(withTitle: "Keep Uploading")
    alert.addButton(withTitle: "Stop and Quit")
    let answer = if let window, window.attachedSheet == nil { await alert.beginSheetModal(for: window) } else { alert.runModal() }
    return answer == .alertSecondButtonReturn
  }

  func allowExit() async -> Bool {
    guard await stopsUploads() else { return false }
    do {
      try? await mcp.stopServer()
      await youTube?.stop()
      await instagram?.stop()
      await linkedIn?.stop()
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
      guard let window else { throw MediaFailure("RECedit window unavailable.") }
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
    guard !editor.timeline.isEmpty, editor.timeline.duration > .zero else {
      throw MediaFailure("Add at least one clip to the timeline before exporting.")
    }
    editor.player.pause()
    try await editor.flush()
    if options.toExportFolder == true {
      let access = try await folders.open(.exports)
      let destination = access.url.appendingPathComponent(MediaFolderStore.fileName(name) + ".mp4")
      return try await export(editor, options: options, to: destination, folder: access)
    }
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.mpeg4Movie]
    panel.nameFieldStringValue = name + ".mp4"
    guard await panel.begin() == .OK, let destination = panel.url else { return nil }
    guard !(UserDefaults.standard.stringArray(forKey: "sourcePaths") ?? []).contains(destination.resolvingSymlinksInPath().path) else {
      throw MediaFailure("Choose a new filename. This is an imported original.")
    }
    return try await export(editor, options: options, to: destination, folder: nil)
  }

  /// With `folder`, saves under a free name and keeps the folder open for the whole export.
  private func export(
    _ editor: EditorSession,
    options: ExportOptions,
    to target: URL,
    folder: FolderAccess?
  ) async throws -> String? {
    guard editor.export == nil else { throw MediaFailure("Editor unavailable or already exporting.") }
    let job = MovieExport()
    editor.export = job
    defer { withExtendedLifetime(folder) { editor.export = nil } }
    try await storage.protect(target)
    let destination: URL
    do {
      var project = editor.project
      var timeline = editor.timeline
      if let json = options.rangeJson {
        try project.select(JSONDecoder().decode([[Int64]].self, from: Data(json.utf8)))
        timeline = try await EditComposition.make(project, editor.url, projectFolder: editor.folder)
      }
      destination = try await job.write(
        timeline, edit: project.edit, options: options, to: target, keepExisting: folder != nil)
    } catch is CancellationError { return nil }
    exportedURL = destination
    exportedLoudness = job.loudness
    exportedFolder = folder
    if editor.project.media.isEmpty || EditComposition.usesMultiAssetTimeline(editor.project) {
      var updated = editor.project
      updated.lastExport = destination.path
      updated.exportedAt = Date().timeIntervalSince1970
      try await storage.saveProject(updated, id: updated.id)
    } else {
      try await storage.save(editor.project.id, edit: editor.project.edit, exported: destination)
    }
    return destination.path
  }
  func cancelExport() async { editor?.export?.cancel() }

  /// What the open project shows now, for an upload in the background.
  func movieForUpload(_ id: String) async throws -> UploadMovie {
    guard let editor, editor.project.id == id, !editor.previewing else { throw MediaFailure("Open the project first.") }
    guard !editor.timeline.isEmpty, editor.timeline.duration > .zero else {
      throw MediaFailure("Add at least one clip to the timeline first.")
    }
    try await editor.flush()
    return UploadMovie(id, editor.timeline, editor.project.edit)
  }

  // Phase 10: Multi-clip projects & asset pool
  func createEmptyProject(name: String, layoutJson: String?, scriptText: String?) async throws -> String {
    let layout = try CanvasLayout.decode(layoutJson)
    let script: ProjectScript?
    if let scriptText, !scriptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      script = ProjectScript(text: scriptText, updatedAt: Date().timeIntervalSince1970, version: 1)
    } else {
      script = nil
    }
    let (project, _) = try await storage.createEmptyProject(name: name, layout: layout, script: script)
    return project.id
  }

  func createAiPlaceholder(
    projectId: String,
    label: String,
    durationMs: Int64,
    width: Int64,
    height: Int64,
    prompt: String?,
    scriptBeatRef: String?,
    transcriptRef: String?
  ) async throws -> String {
    if let editor, editor.project.id == projectId {
      try await editor.flush()
    }
    let asset = try await storage.createAiPlaceholder(
      projectId,
      label: label,
      durationMs: durationMs,
      width: Int(width),
      height: Int(height),
      prompt: prompt,
      scriptBeatRef: scriptBeatRef,
      transcriptRef: transcriptRef
    )
    if let editor, editor.project.id == projectId {
      let (reloaded, _) = try await storage.load(projectId)
      try await editor.syncProject(reloaded)
    }
    return try asset.jsonString()
  }

  func importAsset(projectId: String) async throws -> String? {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie, .png, .jpeg, .webP]
    panel.allowsMultipleSelection = false
    guard await panel.begin() == .OK, let url = panel.url else { return nil }
    if let editor, editor.project.id == projectId {
      try await editor.flush()
    }
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    let asset = try await storage.importAsset(projectId, from: url, origin: "imported")
    if let editor, editor.project.id == projectId {
      let (reloaded, _) = try await storage.load(projectId)
      try await editor.syncProject(reloaded)
    }
    return try asset.jsonString()
  }

  /// Shows files that were added to the project on disk in the open editor.
  private func syncEditor(_ projectId: String) async throws {
    guard let editor, editor.project.id == projectId else { return }
    let (reloaded, _) = try await storage.load(projectId)
    try await editor.syncProject(reloaded)
  }

  private func flushEditor(_ projectId: String) async throws {
    guard let editor, editor.project.id == projectId else { return }
    try await editor.flush()
  }

  func importAssets(projectId: String) async throws -> [String] {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = SchemaV2.allowedExtensions.sorted().compactMap { UTType(filenameExtension: $0) }
    panel.allowsMultipleSelection = true
    guard await panel.begin() == .OK, !panel.urls.isEmpty else { return [] }
    try await flushEditor(projectId)
    let result = try await storage.importAssets(projectId, from: panel.urls)
    try await syncEditor(projectId)
    if !result.failed.isEmpty { showFailedImports(result.failed) }
    return try result.assets.map { try $0.jsonString() }
  }

  private func showFailedImports(_ names: [String]) {
    let alert = NSAlert()
    alert.messageText = names.count == 1 ? "One file was not imported" : "\(names.count) files were not imported"
    let more = names.count > 10 ? "\nand \(names.count - 10) more" : ""
    alert.informativeText = names.prefix(10).joined(separator: "\n") + more
    if let window { alert.beginSheetModal(for: window) } else { alert.runModal() }
  }

  func chooseMediaFolder(folder: MediaFolder) async throws -> MediaFolderInfo? {
    try await folders.choose(folder)
  }

  func mediaFolder(folder: MediaFolder) async throws -> MediaFolderInfo? { await folders.info(folder) }

  func forgetMediaFolder(folder: MediaFolder) async throws { folders.forget(folder) }

  func importFolderFiles() async throws -> [FolderFile] {
    let access = try await folders.open(.imports)
    return await Task.detached { MediaFolderStore.files(in: access.url) }.value
  }

  func importFolderFile(projectId: String, path: String, label: String?, origin: String) async throws -> String {
    guard origin == "imported" || origin == "ai_generated" else { throw MediaFailure("Invalid asset origin.") }
    let access = try await folders.open(.imports)
    defer { withExtendedLifetime(access) {} }
    let file = try MediaFolderStore.resolve(path, in: access.url)
    try await flushEditor(projectId)
    let asset = try await storage.importAsset(projectId, from: file, origin: origin, label: label)
    try await syncEditor(projectId)
    return try asset.jsonString()
  }

  func voices() async throws -> [VoiceInfo] { VoiceService.voices() }

  func createVoiceAsset(request: VoiceRequest) async throws -> String {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString).m4a")
    defer { try? FileManager.default.removeItem(at: file) }
    try await voice.synthesize(request, to: file)
    try await flushEditor(request.projectId)
    let label = request.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let asset = try await storage.importAsset(
      request.projectId,
      from: file,
      origin: "ai_generated",
      label: label.isEmpty ? Self.voiceLabel(request.text) : label,
      prompt: SchemaV2.clampUTF8(request.text, maxBytes: SchemaV2.maxPromptBytes)
    )
    try await syncEditor(request.projectId)
    return try asset.jsonString()
  }

  /// The first words of a spoken text, as a name for its asset.
  static func voiceLabel(_ text: String) -> String {
    let words = text.split(whereSeparator: \.isWhitespace)
    let label = words.prefix(6).joined(separator: " ")
    if label.count > 60 { return label.prefix(59) + "…" }
    return words.count > 6 ? label + "…" : label.isEmpty ? "Voice" : label
  }

  func commitAssetUpload(
    uploadId: String,
    origin: String,
    prompt: String?,
    scriptBeatRef: String?,
    transcriptRef: String?,
    replaceClipId: String?
  ) async throws -> String {
    guard let editor else {
      throw MediaFailure("Open the project first.")
    }
    try await editor.flush()
    let result = try await uploads.commitAsAsset(
      uploadId: uploadId,
      origin: origin,
      prompt: prompt,
      scriptBeatRef: scriptBeatRef,
      transcriptRef: transcriptRef,
      replaceClipId: replaceClipId,
      expectedProjectId: editor.project.id
    )
    try await editor.syncProject(result.project)
    if let replacedClip = result.replacedClip {
      return "{\"asset\":\(try result.asset.jsonString()),\"replacedClip\":\(try replacedClip.jsonString())}"
    }
    return "{\"asset\":\(try result.asset.jsonString())}"
  }

  func revealAsset(projectId: String, assetId: String) async throws {
    let folder = try await storage.location(projectId)
    let project = try ProjectStorageService.read(folder)
    guard let asset = project.assets.first(where: { $0.id.lowercased() == assetId.lowercased() }) else {
      throw MediaFailure("Asset not found.")
    }
    guard let relative = asset.relativeMediaPath else {
      throw MediaFailure("Placeholder assets do not have a media file on disk.")
    }
    let fileURL = try await storage.validateMediaAssetPath(relative: relative, in: folder)
    NSWorkspace.shared.activateFileViewerSelecting([fileURL])
  }

  func deleteAsset(projectId: String, assetId: String) async throws {
    if let editor, editor.project.id == projectId {
      try await editor.flush()
    }
    try await storage.deleteAsset(projectId, assetId: assetId)
    if let editor, editor.project.id == projectId {
      let (reloaded, _) = try await storage.load(projectId)
      try await editor.syncProject(reloaded)
    }
  }

  func finalizeRecordedAsset(
    projectId: String,
    assetId: String,
    label: String,
    captureMode: String
  ) async throws -> String {
    guard ["screen_camera", "screen_only", "camera_only"].contains(captureMode) else {
      throw MediaFailure("Invalid capture mode: \(captureMode).")
    }
    guard UUID(uuidString: assetId) != nil else {
      throw MediaFailure("Invalid asset identifier.")
    }
    if let editor, editor.project.id == projectId {
      try await editor.flush()
    }
    let folder = try await storage.location(projectId)
    var project = try ProjectStorageService.read(folder)
    func response(_ primary: ProjectAsset, _ value: MovieProject) throws -> String {
      guard let cameraId = primary.metadata?.takeCameraId,
            let camera = value.assets.first(where: { $0.id == cameraId }),
            let take = value.assetFolders.first(where: { $0.id == primary.folderId }) else {
        return try primary.jsonString()
      }
      let encoded = try JSONEncoder().encode(primary)
      guard var result = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else {
        throw MediaFailure("Invalid recorded asset metadata.")
      }
      result["takeFolder"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(take))
      result["takeCamera"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(camera))
      return String(decoding: try JSONSerialization.data(withJSONObject: result), as: UTF8.self)
    }
    if let existing = project.assets.first(where: { $0.id.lowercased() == assetId.lowercased() }) {
      return try response(existing, project)
    }
    let masterPath = "Media/Assets/\(assetId).mov"
    let master = try await storage.validateMediaAssetPath(relative: masterPath, in: folder)
    var primaryPath = masterPath
    var metadata = AssetMetadata(captureMode: captureMode)
    var webcam: ProjectAsset?
    if captureMode == "screen_camera" {
      let takePath = "Media/Assets/\(assetId)"
      let takeDir = folder.appendingPathComponent(takePath)
      try await storage.splitRecordedTake(master: master, directory: takeDir)
      primaryPath = takePath + "/screen.mov"
      let cameraId = UUID().uuidString
      metadata.takeCameraId = cameraId
      webcam = try await storage.inspectAsset(at: takeDir.appendingPathComponent("webcam.mov"),
        id: cameraId, kind: "camera_only", label: "Webcam", origin: "recorded",
        relativeMediaPath: takePath + "/webcam.mov", metadata: AssetMetadata(captureMode: "camera_only"))
      webcam?.folderId = assetId
    }
    var asset = try await storage.inspectAsset(
      at: folder.appendingPathComponent(primaryPath), id: assetId, kind: captureMode,
      label: webcam == nil ? label : "Screen", origin: "recorded",
      relativeMediaPath: primaryPath, metadata: metadata)
    // Load the latest metadata after asynchronous exports, preserving other saved edits.
    project = try ProjectStorageService.read(folder)
    if let existing = project.assets.first(where: { $0.id == assetId }) { return try response(existing, project) }
    if var webcam {
      // Both source intervals use the clock of the original multitrack recording.
      let duration = max(asset.mediaDurationMs, webcam.mediaDurationMs)
      asset.mediaDurationMs = duration
      webcam.mediaDurationMs = duration
      asset.folderId = assetId
      project.assetFolders.append(AssetFolder(id: assetId, name: label, parentId: nil,
        createdAt: Date().timeIntervalSince1970))
      project.assets.append(webcam)
    }
    project.assets.append(asset)
    try project.validateV2()
    try await storage.saveProject(project, id: project.id)
    if let editor, editor.project.id == projectId {
      let (reloaded, _) = try await storage.load(projectId)
      try await editor.syncProject(reloaded)
    }
    return try response(asset, project)
  }

  func getAssetThumbnail(projectId: String, assetId: String, timeMs: Int64) async throws -> String? {
    try await cache.assetThumbnail(projectId: projectId, assetId: assetId, timeMs: timeMs)
  }

  func getAssetWaveform(projectId: String, assetId: String) async throws -> [Double] {
    try await cache.assetWaveform(projectId: projectId, assetId: assetId)
  }

  func openAssetPreview(projectId: String, assetId: String) async throws -> String {
    assetPreview?.close()
    assetPreview = nil
    if let editor, editor.player.rate != 0 {
      editor.command(.playPause, 0)
    }
    let folder = try await storage.location(projectId)
    let project = try ProjectStorageService.read(folder)
    guard let asset = project.assets.first(where: { $0.id.lowercased() == assetId.lowercased() }) else {
      throw MediaFailure("Asset not found.")
    }
    if asset.kind == "ai_placeholder" {
      throw MediaFailure("AI placeholder slots do not have playable video yet.")
    }
    if asset.kind == "image" {
      throw MediaFailure("Static images use the image preview dialog.")
    }
    guard let relative = asset.relativeMediaPath else {
      throw MediaFailure("Asset has no media file.")
    }
    let fileURL = try await storage.validateMediaAssetPath(relative: relative, in: folder)
    let opened = try await AssetPreviewSession.open(fileURL: fileURL, registry: registry)
    assetPreview = opened.session
    return opened.metadataJson
  }

  func assetPreviewCommand(action: String, value: Double) async throws {
    assetPreview?.command(action, value: value)
  }

  func assetPreviewStatus() async throws -> String {
    guard let assetPreview else {
      return "{\"positionMs\":0,\"durationMs\":0,\"playing\":false,\"muted\":false,\"volume\":1,\"ended\":false,\"error\":\"\"}"
    }
    return try assetPreview.status()
  }

  func closeAssetPreview() async throws {
    assetPreview?.close()
    assetPreview = nil
  }

  // Phase 11: Project YouTube metadata & custom thumbnail
  func updateProjectMetadata(id: String, name: String?, description: String?, tags: [String]?) async throws -> String {
    if let editor, editor.project.id == id {
      try await editor.flush()
    }
    let updated = try await storage.updateProjectMetadata(id, name: name, description: description, tags: tags)
    if let editor, editor.project.id == id {
      editor.updateMetadata(name: name, description: description, tags: tags)
    }
    return try updated.jsonString()
  }

  func setPublishTexts(id: String, json: String?) async throws {
    let texts = try json.map(PublishTexts.init(json:))
    if let editor, editor.project.id == id { try await editor.flush() }
    try await storage.setPublishTexts(id, texts)
    if let editor, editor.project.id == id { editor.updatePublishTexts(texts) }
  }

  func beginThumbnailUpload(projectId: String, mimeType: String, expectedBytes: Int64) async throws -> String {
    guard let editor, editor.project.id == projectId else {
      throw MediaFailure("Open the project first.")
    }
    return try await uploads.beginThumbnail(projectId: projectId, mimeType: mimeType, expectedBytes: expectedBytes)
  }

  func appendThumbnailChunk(uploadId: String, offset: Int64, chunk: FlutterStandardTypedData) async throws -> Int64 {
    try await uploads.appendThumbnail(uploadId: uploadId, offset: offset, data: chunk.data)
  }

  func commitThumbnailUpload(uploadId: String) async throws -> String {
    guard let editor else {
      throw MediaFailure("Open the project first.")
    }
    try await editor.flush()
    let updated = try await uploads.commitThumbnail(uploadId: uploadId, expectedProjectId: editor.project.id)
    editor.updateCustomThumbnail(updated.customThumbnailPath)
    return try updated.jsonString()
  }

  func abortThumbnailUpload(uploadId: String) async throws {
    await uploads.abortThumbnail(uploadId: uploadId)
  }

  func setThumbnailFromAsset(projectId: String, assetId: String) async throws -> String {
    guard let editor, editor.project.id == projectId else {
      throw MediaFailure("Open the project first.")
    }
    try await editor.flush()
    let updated = try await storage.saveProjectThumbnail(projectId, fromAsset: assetId)
    editor.updateCustomThumbnail(updated.customThumbnailPath)
    return try updated.jsonString()
  }

  func clearProjectThumbnail(projectId: String) async throws {
    if let editor, editor.project.id == projectId {
      try await editor.flush()
    }
    let updated = try await storage.clearProjectThumbnail(projectId)
    if let editor, editor.project.id == projectId {
      editor.updateCustomThumbnail(updated.customThumbnailPath)
    }
  }

  func getProjectThumbnailPath(projectId: String) async throws -> String? {
    try await storage.projectThumbnailURL(projectId)?.path
  }

  func exportProjectThumbnail(projectId: String, suggestedName: String) async throws -> String? {
    let sourceURL: URL
    if let customURL = try await storage.projectThumbnailURL(projectId) {
      sourceURL = customURL
    } else {
      let folder = try await storage.location(projectId)
      let project = try ProjectStorageService.read(folder)
      let fallbackURL = folder.appendingPathComponent(project.thumbnail)
      guard FileManager.default.isReadableFile(atPath: fallbackURL.path) else {
        throw MediaFailure("No thumbnail available to export.")
      }
      sourceURL = fallbackURL
    }

    let ext = sourceURL.pathExtension.lowercased()
    let allowedTypes: [UTType]
    switch ext {
    case "png": allowedTypes = [.png]
    case "webp": allowedTypes = [.webP]
    default: allowedTypes = [.jpeg]
    }

    let trimmed = suggestedName.trimmingCharacters(in: .whitespacesAndNewlines)
    let baseName = trimmed.isEmpty ? "thumbnail" : (trimmed as NSString).deletingPathExtension
    let panel = NSSavePanel()
    panel.allowedContentTypes = allowedTypes
    panel.nameFieldStringValue = "\(baseName).\(ext.isEmpty ? "jpg" : ext)"
    guard await panel.begin() == .OK, let destination = panel.url else { return nil }
    try await storage.protect(destination)
    let data = try Data(contentsOf: sourceURL)
    try data.write(to: destination, options: .atomic)
    return destination.path
  }
}
