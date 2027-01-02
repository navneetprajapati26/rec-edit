import AppKit
import AVFoundation
import ImageIO

/// The app's own folder. It was called FrameCast before the app became RECedit.
enum AppFolder {
  static let url: URL = {
    // Tests run inside the app. They must never move or change the user's library.
    if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
      return FileManager.default.temporaryDirectory.appendingPathComponent("RECeditTests-" + UUID().uuidString)
    }
    return adopt(in: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])
  }()

  /// New projects go to the first. The second still holds what older versions put there.
  static let trashNames = [".RECeditTrash", ".FrameCastTrash"]

  /// Moves the old folder to the new name and returns the one to use.
  static func adopt(in support: URL) -> URL {
    let old = support.appendingPathComponent("FrameCast")
    let new = support.appendingPathComponent("RECedit")
    guard FileManager.default.fileExists(atPath: old.path) else { return new }
    merge(old, into: new)
    return FileManager.default.fileExists(atPath: new.path) ? new : old
  }

  /// Moves whatever is missing at the destination. Anything found in both places stays
  /// where it is, so nothing is ever replaced or deleted.
  private static func merge(_ old: URL, into new: URL) {
    let fm = FileManager.default
    guard fm.fileExists(atPath: new.path) else {
      try? fm.moveItem(at: old, to: new)
      return
    }
    guard UUID(uuidString: old.lastPathComponent) == nil,
          let items = try? fm.contentsOfDirectory(at: old, includingPropertiesForKeys: nil) else { return }
    for item in items { merge(item, into: new.appendingPathComponent(item.lastPathComponent)) }
    rmdir(old.path) // only succeeds when it is empty
  }
}

actor ProjectStorageService {
  static let shared = ProjectStorageService()
  static let visualExtensions = Set(["mp4", "mov", "m4v"])
  static let maxVisualBytes: Int64 = 500 * 1024 * 1024
  private static let allowedVisualCodecs: Set<CMVideoCodecType> = [
    kCMVideoCodecType_H264,
    kCMVideoCodecType_HEVC,
    kCMVideoCodecType_HEVCWithAlpha,
    kCMVideoCodecType_AppleProRes422,
    kCMVideoCodecType_AppleProRes422HQ,
    kCMVideoCodecType_AppleProRes422LT,
    kCMVideoCodecType_AppleProRes422Proxy,
    kCMVideoCodecType_AppleProRes4444,
    kCMVideoCodecType_AppleProRes4444XQ,
  ]
  private let fm = FileManager.default
  private let support: URL
  private var roots: [String: URL] = [:]
  private var locations: [String: URL] = [:]
  private var initialized = false
  private let defaults: UserDefaults
  private var active: String { defaults.string(forKey: "activeLibrary") ?? "default" }
  private var bookmarks: [String: Data] { defaults.dictionary(forKey: "libraries") as? [String: Data] ?? [:] }

  init(base: URL? = nil, defaults: UserDefaults = .standard) {
    support = base ?? AppFolder.url
    self.defaults = defaults
  }

  private func prepare() throws {
    if !initialized {
      let root = support.appendingPathComponent("Projects")
      try fm.createDirectory(at: root, withIntermediateDirectories: true)
      roots["default"] = root
      initialized = true
    }
    for (key, data) in bookmarks where roots[key] == nil {
      var stale = false
      guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                               relativeTo: nil, bookmarkDataIsStale: &stale),
            url.startAccessingSecurityScopedResource() else { continue }
      roots[key] = url
      if stale, let updated = try? url.bookmarkData(options: .withSecurityScope) {
        var all = bookmarks
        all[key] = updated
        defaults.set(all, forKey: "libraries")
      }
    }
  }

  func select(_ url: URL?) throws {
    try prepare()
    guard let url else { defaults.removeObject(forKey: "activeLibrary"); return }
    guard fm.isWritableFile(atPath: url.path) else { throw MediaFailure("Choose a writable directory.") }
    let key = url.standardizedFileURL.path
    if key == roots["default"]?.path { defaults.removeObject(forKey: "activeLibrary"); return }
    var all = bookmarks
    all[key] = try url.bookmarkData(options: .withSecurityScope)
    defaults.set(all, forKey: "libraries")
    roots.removeValue(forKey: key)?.stopAccessingSecurityScopedResource()
    try prepare()
    guard roots[key] != nil else { throw MediaFailure("Select the folder again to authorize it.") }
    defaults.set(key, forKey: "activeLibrary")
  }

  func activeRoot() throws -> URL {
    try prepare()
    guard let root = roots[active], fm.isWritableFile(atPath: root.path) else {
      throw MediaFailure("Storage offline or read-only. Reconnect the drive or choose a folder in Settings.")
    }
    return root
  }

  func info() throws -> String {
    try prepare()
    let root = roots[active]
    let free = try? root?.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
      .volumeAvailableCapacityForImportantUsage
    var used: Int64 = 0
    if let root {
      for folder in folders(root) + trashed(root) {
        guard let files = fm.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey]) else { continue }
        for case let url as URL in files {
          used += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
      }
    }
    let missing = bookmarks.keys.filter { key in
      guard let url = roots[key] else { return true }
      return !fm.isReadableFile(atPath: url.path)
    }
    let data: [String: Any] = ["path": root?.path ?? active, "used": used, "free": free ?? -1,
                               "offline": Array(missing), "available": (try? activeRoot()) != nil]
    return String(decoding: try JSONSerialization.data(withJSONObject: data), as: UTF8.self)
  }

  private func trashed(_ root: URL) -> [URL] {
    AppFolder.trashNames.flatMap { folders(root.appendingPathComponent($0)) }
  }

  private func folders(_ root: URL) -> [URL] {
    let list = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey])) ?? []
    return list.filter { UUID(uuidString: $0.lastPathComponent) != nil &&
      (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false &&
      fm.fileExists(atPath: $0.appendingPathComponent("project.json").path) }
  }

  static func read(_ folder: URL) throws -> MovieProject {
    let data = try Data(contentsOf: folder.appendingPathComponent("project.json"))
    let project = try MovieProject.decode(data)
    guard project.id == folder.lastPathComponent else { throw MediaFailure("Project identity mismatch.") }
    return project
  }

  static func write(_ project: MovieProject, to folder: URL) throws {
    let fm = FileManager.default
    let backupsDir = folder.appendingPathComponent("Backups")
    try fm.createDirectory(at: backupsDir, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent("project.json")
    let encoded = try JSONEncoder().encode(project)
    _ = try MovieProject.decode(encoded)
    if let old = try? Data(contentsOf: url),
       let valid = try? MovieProject.decode(old),
       valid.id == project.id {
      let oldHeader = try? JSONSerialization.jsonObject(with: old) as? [String: Any]
      let oldVersion = (oldHeader?["version"] as? Int) ?? -1
      if project.version >= 2 && (oldVersion == 0 || oldVersion == 1) {
        let migrationBackup = backupsDir.appendingPathComponent("v1-before-v2.json")
        if !fm.fileExists(atPath: migrationBackup.path) {
          try old.write(to: migrationBackup, options: .atomic)
        }
      }
      if project.version >= 3 && oldVersion == 2 {
        let migrationBackup = backupsDir.appendingPathComponent("v2-before-v3.json")
        if !fm.fileExists(atPath: migrationBackup.path) {
          try old.write(to: migrationBackup, options: .atomic)
        }
      }
      try old.write(to: backupsDir.appendingPathComponent("previous.json"), options: .atomic)
    }
    try encoded.write(to: url, options: .atomic)
  }

  func createEmptyProject(
    name: String,
    layout: CanvasLayout = .init(),
    script: ProjectScript? = nil,
    root: URL? = nil
  ) throws -> (MovieProject, URL) {
    let library = try root ?? activeRoot()
    let free = try library.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
    if let bytes = free.volumeAvailableCapacityForImportantUsage, bytes < 50_000_000 {
      throw MediaFailure("Free up disk space before creating a project.")
    }
    try layout.validate()
    try script?.validate()
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let resolvedName = trimmed.isEmpty
      ? Date().formatted(date: .abbreviated, time: .standard)
      : trimmed
    let now = Date().timeIntervalSince1970
    var project = MovieProject(
      name: resolvedName,
      created: now,
      modified: now,
      duration: 0,
      editedDuration: 0,
      media: "",
      flattened: false,
      status: "ready",
      width: Int(layout.width),
      height: Int(layout.height),
      fps: 30.0,
      audioRate: 0.0,
      channels: 0,
      initialLayout: layout,
      edit: EditState(layout: layout, ranges: [], volume: 1.0, muted: false),
      script: script,
      assets: [],
      clips: [],
      groups: []
    )
    project.modified = now
    try project.validateV2()
    let folder = library.appendingPathComponent(project.id)
    for component in ["Media", "Media/Assets", "Media/Visuals", "Backups", "Cache"] {
      try fm.createDirectory(at: folder.appendingPathComponent(component), withIntermediateDirectories: true)
    }
    try Self.write(project, to: folder)
    locations[project.id] = folder
    return (project, folder)
  }

  func saveProject(_ project: MovieProject, id: String) throws {
    guard project.id == id else {
      throw MediaFailure("Project identity mismatch.")
    }
    var updated = project
    updated.version = MovieProject.currentVersion
    try updated.validateV2()
    if !updated.assets.isEmpty || !updated.clips.isEmpty { updated.sourcesAdopted = true }
    updated.editedDuration = updated.editedLengthMs
    updated.modified = Date().timeIntervalSince1970
    let folder = try location(id)
    try Self.write(updated, to: folder)
    try? fm.removeItem(at: folder.appendingPathComponent(updated.thumbnail))
  }

  func create(layout: CanvasLayout, root: URL? = nil, legacy: String? = nil,
              source: URL? = nil, recordingMode: String? = nil,
              script: ProjectScript? = nil) throws -> (MovieProject, URL) {
    let library = try root ?? activeRoot()
    let free = try library.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
    if let bytes = free.volumeAvailableCapacityForImportantUsage, bytes < 50_000_000 {
      throw MediaFailure("Free up disk space before creating a project.")
    }
    var project = MovieProject(name: Date().formatted(date: .abbreviated, time: .standard))
    project.edit.layout = layout
    project.initialLayout = layout
    project.recordingMode = recordingMode
    try script?.validate()
    project.script = script
    if let source {
      project.flattened = true
      project.name = source.deletingPathExtension().lastPathComponent
      project.media = "Media/original." + source.pathExtension.lowercased()
      project.legacy = legacy
      project.created = (try? source.resourceValues(forKeys: [.creationDateKey]).creationDate?.timeIntervalSince1970) ?? project.created
    }
    let folder = library.appendingPathComponent(project.id)
    for component in ["Media", "Backups", "Cache"] {
      try fm.createDirectory(at: folder.appendingPathComponent(component), withIntermediateDirectories: true)
    }
    try Self.write(project, to: folder)
    locations[project.id] = folder
    return (project, folder)
  }

  func location(_ id: String) throws -> URL {
    guard let folder = locations[id], fm.isReadableFile(atPath: folder.path) else {
      throw MediaFailure("Project unavailable. Reconnect its storage and refresh.")
    }
    return folder
  }

  func load(_ id: String) throws -> (MovieProject, URL) {
    let folder = try location(id)
    let project = try Self.read(folder)
    if project.media.isEmpty {
      return (project, folder)
    }
    let url = folder.appendingPathComponent(project.media)
    guard fm.isReadableFile(atPath: url.path), url.resolvingSymlinksInPath().path.hasPrefix(folder.resolvingSymlinksInPath().path + "/") else {
      throw MediaFailure("Missing media. Reveal the project and restore its Media folder.")
    }
    return (project, url)
  }

  func finalize(_ id: String, offsets: [String: Double]? = nil) async throws -> MovieProject {
    var (project, url) = try load(id)
    try await project.inspect(url)
    if let offsets { project.firstSampleOffsets = offsets }
    try Self.write(project, to: location(id))
    return project
  }

  func add(_ source: URL, legacy: Bool = false) async throws -> MovieProject {
    try prepare()
    let (project, folder) = try create(layout: .init(), root: legacy ? roots["default"] : nil,
                                        legacy: legacy ? source.lastPathComponent : nil, source: source)
    try fm.copyItem(at: source, to: folder.appendingPathComponent(project.media))
    return try await finalize(project.id)
  }

  func list() async throws -> [String] {
    try prepare()
    var result: [String] = []
    var imported = Set(defaults.stringArray(forKey: "legacyMovies") ?? [])
    var visited = Set<String>()
    for root in roots.values {
      for trash in [false, true] {
        for folder in (trash ? trashed(root) : folders(root)) {
          let id = folder.lastPathComponent
          guard visited.insert(id).inserted else { continue }
          locations[id] = folder
          do {
            let project = try Self.read(folder)
            if let name = project.legacy { imported.insert(name) }
            let missing = !project.media.isEmpty
              && !fm.isReadableFile(atPath: folder.appendingPathComponent(project.media).path)
            result.append(try summary(project, trash, missing ? "missing" : project.status))
          } catch {
            var damaged = MovieProject(name: "Metadata unavailable · " + String(id.prefix(8)))
            damaged.id = id
            result.append(try summary(damaged, trash, "metadata"))
          }
        }
      }
    }
    let old = support.appendingPathComponent("Recordings")
    let files = (try? fm.contentsOfDirectory(at: old, includingPropertiesForKeys: nil)) ?? []
    for url in files where url.pathExtension.lowercased() == "mov" && !imported.contains(url.lastPathComponent) {
      do {
        let project = try await add(url, legacy: true)
        imported.insert(url.lastPathComponent)
        result.append(try summary(project, false, "ready"))
      } catch {
        if let folder = locations.values.first(where: { (try? Self.read($0).legacy) == url.lastPathComponent }) {
          result.append(try summary(Self.read(folder), false, "recording"))
        } else { throw error }
      }
    }
    defaults.set(Array(imported), forKey: "legacyMovies")
    return result
  }

  private func summary(_ p: MovieProject, _ trash: Bool, _ status: String) throws -> String {
    let bytes: Int
    if p.media.isEmpty {
      bytes = 0
    } else {
      bytes = (try? location(p.id).appendingPathComponent(p.media).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }
    var fields: [String: Any] = [
      "width": p.width,
      "height": p.height,
      "bytes": bytes,
      "id": p.id,
      "name": p.name,
      "created": p.created,
      "modified": p.modified,
      "duration": p.editedDuration,
      "flat": p.flattened,
      "trash": trash,
      "status": status,
      "recordingMode": p.recordingMode ?? "screen_camera",
      "hasScript": !(p.script?.text.isEmpty ?? true),
      "version": p.version,
      "assetCount": p.assets.count,
      "clipCount": p.clips.count,
      "groupCount": p.groups.count,
      "assetFolderCount": p.assetFolders.count,
      "description": p.description,
      "tags": p.tags,
      "hasCustomThumbnail": p.customThumbnailPath != nil,
    ]
    if let customThumbnailPath = p.customThumbnailPath {
      fields["customThumbnailPath"] = customThumbnailPath
    }
    return String(decoding: try JSONSerialization.data(withJSONObject: fields), as: UTF8.self)
  }

  @discardableResult
  func saveScript(_ id: String, text: String) throws -> ProjectScript? {
    let folder = try location(id)
    var project = try Self.read(folder)
    let now = Date().timeIntervalSince1970
    let saved: ProjectScript?
    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      saved = nil
    } else {
      let script = ProjectScript(text: text, updatedAt: now, version: 1)
      try script.validate()
      saved = script
    }
    project.script = saved
    project.modified = now
    try Self.write(project, to: folder)
    return saved
  }

  func save(_ id: String, edit: EditState, exported: URL? = nil) throws {
    var (project, _) = try load(id)
    try edit.validate(project.duration, allowEmptyRanges: project.allowsEmptyRanges)
    let folder = try location(id)
    let editChanged = project.edit != edit
    // An older recording that never got its clips.
    let needsTimeline = project.assets.isEmpty && project.clips.isEmpty && !project.sourcesAdopted
    project.setEditWithoutClips(edit)
    if editChanged && !project.media.isEmpty && needsTimeline {
      project.rebuildTimelineFromRecording()
    }
    project.editedDuration = project.editedLengthMs
    project.modified = Date().timeIntervalSince1970
    if let exported {
      project.lastExport = exported.path
      project.exportedAt = project.modified
    }
    try Self.write(project, to: folder)
    try? fm.removeItem(at: folder.appendingPathComponent(project.thumbnail))
  }

  func manage(_ id: String, action: LibraryAction, name: String) async throws -> String {
    let folder = try location(id)
    let trashed = AppFolder.trashNames.contains(folder.deletingLastPathComponent().lastPathComponent)
    let root = trashed ? folder.deletingLastPathComponent().deletingLastPathComponent() : folder.deletingLastPathComponent()
    if action == .reveal { return folder.path }
    if action == .recover {
      if (try? Self.read(folder)) == nil {
        let current = try? JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("project.json"))) as? [String: Any]
        if let version = current?["version"] as? Int, version > MovieProject.currentVersion { throw MediaFailure("Newer project version. Update RECedit.") }
        let data = try Data(contentsOf: folder.appendingPathComponent("Backups/previous.json"))
        let backup = try MovieProject.decode(data)
        guard backup.id == id else { throw MediaFailure("Backup does not match this project.") }
        try Self.write(backup, to: folder)
      }
      let recovered = try Self.read(folder)
      if !recovered.media.isEmpty {
        _ = try await finalize(id)
      }
      return id
    }
    var project = try Self.read(folder)
    switch action {
    case .rename:
      project.name = name
      project.modified = Date().timeIntervalSince1970
      try Self.write(project, to: folder)
    case .duplicate:
      let original = try load(id).1
      project.id = UUID().uuidString
      project.name += " copy"
      project.legacy = nil
      project.created = Date().timeIntervalSince1970
      project.modified = project.created
      project.lastExport = nil
      project.exportedAt = nil
      let destination = root.appendingPathComponent(project.id)
      for path in ["Media", "Backups", "Cache"] {
        try fm.createDirectory(at: destination.appendingPathComponent(path), withIntermediateDirectories: true)
      }
      if !project.media.isEmpty {
        try fm.copyItem(at: original, to: destination.appendingPathComponent(project.media))
      }
      for subdir in ["Media/Visuals", "Media/Assets", "Media/Thumbnails"] {
        let sourceSubdir = folder.appendingPathComponent(subdir)
        var isDirectory: ObjCBool = false
        if fm.fileExists(atPath: sourceSubdir.path, isDirectory: &isDirectory), isDirectory.boolValue {
          try fm.copyItem(at: sourceSubdir, to: destination.appendingPathComponent(subdir))
        }
      }
      try Self.write(project, to: destination)
      locations[project.id] = destination
    case .trash, .restore:
      guard trashed == (action == .restore) else { throw MediaFailure("Refresh the library first.") }
      let parent = trashed ? root : root.appendingPathComponent(AppFolder.trashNames[0])
      try fm.createDirectory(at: parent, withIntermediateDirectories: true)
      let target = parent.appendingPathComponent(id)
      try fm.moveItem(at: folder, to: target)
      locations[id] = target
    case .deletePermanently:
      guard trashed, name == project.name else { throw MediaFailure("Confirm deletion from Trash.") }
      try fm.removeItem(at: folder)
      locations[id] = nil
    default: break
    }
    return project.id
  }

  func validateVisualAsset(at url: URL) async throws -> Int64 {
    let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
    guard values.isSymbolicLink != true, values.isRegularFile == true else {
      throw MediaFailure("Choose a regular video file (symlinks are not allowed).")
    }
    let ext = url.pathExtension.lowercased()
    guard Self.visualExtensions.contains(ext) else {
      throw MediaFailure("Unsupported visual clip format. Choose an MP4, MOV, or M4V file.")
    }
    let fileSize = Int64(values.fileSize ?? 0)
    guard fileSize > 0, fileSize <= Self.maxVisualBytes else {
      throw MediaFailure("Visual clip must be non-empty and under 500 MB.")
    }
    let asset = AVURLAsset(url: url)
    guard try await asset.load(.isPlayable) else {
      throw MediaFailure("Visual clip is unreadable or unplayable.")
    }
    let length = try await asset.load(.duration)
    guard length.isNumeric, length.seconds > 0.04, length.seconds <= 3600 else {
      throw MediaFailure("Visual clip duration must be between 0.04 and 3600 seconds.")
    }
    let videoTracks = try await asset.loadTracks(withMediaType: .video)
    guard let videoTrack = videoTracks.first,
          let formatDescription = try await videoTrack.load(.formatDescriptions).first else {
      throw MediaFailure("Visual clip has no video track.")
    }
    let codec = CMFormatDescriptionGetMediaSubType(formatDescription)
    guard Self.allowedVisualCodecs.contains(codec) else {
      throw MediaFailure("Unsupported visual clip codec. Use H.264, HEVC, or ProRes.")
    }
    let durationMs = Int64((length.seconds * 1000).rounded(.down))
    guard durationMs > 0 else {
      throw MediaFailure("Visual clip duration is too short.")
    }
    return durationMs
  }

  /// Checks that a file really holds sound, and only sound.
  func validateAudioAsset(at url: URL) async throws {
    let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
    guard values.isSymbolicLink != true, values.isRegularFile == true else {
      throw MediaFailure("Choose a regular audio file (symlinks are not allowed).")
    }
    guard SchemaV2.isAudioFile(url.path) else {
      throw MediaFailure("Unsupported audio format. Choose an M4A, MP3, WAV, AIFF, or CAF file.")
    }
    let fileSize = Int64(values.fileSize ?? 0)
    guard fileSize > 0, fileSize <= Self.maxVisualBytes else {
      throw MediaFailure("Audio file must be non-empty and under 500 MB.")
    }
    let asset = SchemaV2.mediaAsset(url)
    guard let playable = try? await asset.load(.isPlayable), playable,
          let length = try? await asset.load(.duration),
          let sound = try? await asset.loadTracks(withMediaType: .audio),
          let pictures = try? await asset.loadTracks(withMediaType: .video) else {
      throw MediaFailure("Audio file is unreadable or unplayable.")
    }
    guard !sound.isEmpty else { throw MediaFailure("The file has no sound.") }
    guard pictures.isEmpty else {
      throw MediaFailure("The file also contains video. Import it as a video instead.")
    }
    guard length.isNumeric, length.seconds > 0.04, length.seconds <= 3600 else {
      throw MediaFailure("Audio duration must be between 0.04 and 3600 seconds.")
    }
  }

  func importVisualClip(
    _ projectId: String,
    from sourceURL: URL,
    origin: String = "imported",
    label: String? = nil,
    prompt: String? = nil,
    transcriptRef: String? = nil
  ) async throws -> VisualClip {
    guard origin == "imported" || origin == "ai_generated" else {
      throw MediaFailure("Invalid visual clip origin.")
    }
    let (project, _) = try load(projectId)
    guard project.duration > 0 else {
      throw MediaFailure("Project media is not ready.")
    }
    let durationMs = try await validateVisualAsset(at: sourceURL)
    let sourceSize = Int64((try sourceURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    let folder = try location(projectId)
    let free = try folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
    if let available = free.volumeAvailableCapacityForImportantUsage, available < sourceSize + 50_000_000 {
      throw MediaFailure("Free up disk space before importing this visual clip.")
    }
    let visualsDir = folder.appendingPathComponent("Media/Visuals")
    try fm.createDirectory(at: visualsDir, withIntermediateDirectories: true)
    let resolvedVisualsPath = visualsDir.resolvingSymlinksInPath().path
    let clipId = UUID().uuidString
    let ext = sourceURL.pathExtension.lowercased()
    let filename = "\(clipId).\(ext)"
    let relativePath = "Media/Visuals/\(filename)"
    let tempURL = visualsDir.appendingPathComponent(".\(clipId).tmp.\(ext)")
    let destURL = visualsDir.appendingPathComponent(filename)
    guard destURL.resolvingSymlinksInPath().path.hasPrefix(resolvedVisualsPath + "/") else {
      throw MediaFailure("Invalid visual clip destination.")
    }
    try? fm.removeItem(at: tempURL)
    do {
      try fm.copyItem(at: sourceURL, to: tempURL)
      try fm.moveItem(at: tempURL, to: destURL)
    } catch {
      try? fm.removeItem(at: tempURL)
      throw error
    }
    let copiedValues = try destURL.resourceValues(forKeys: [.isSymbolicLinkKey])
    guard copiedValues.isSymbolicLink != true,
          destURL.resolvingSymlinksInPath().path.hasPrefix(resolvedVisualsPath + "/") else {
      try? fm.removeItem(at: destURL)
      throw MediaFailure("Visual clip destination verification failed.")
    }
    let trimmedLabel = label?.trimmingCharacters(in: .whitespacesAndNewlines)
    let resolvedLabel = (trimmedLabel?.isEmpty == false)
      ? trimmedLabel!
      : sourceURL.deletingPathExtension().lastPathComponent
    let clip = VisualClip(
      id: clipId,
      label: resolvedLabel,
      relativeMediaPath: relativePath,
      mediaDurationMs: durationMs,
      sourceStartMs: 0,
      sourceEndMs: durationMs,
      timelineStartMs: 0,
      timelineEndMs: min(durationMs, project.duration),
      muted: true,
      volume: 0.0,
      fitMode: "fit",
      origin: origin,
      prompt: prompt,
      transcriptRef: transcriptRef
    )
    try clip.validate(projectDuration: project.duration)
    return clip
  }

  func validateMediaAssetPath(relative: String, in folder: URL) throws -> URL {
    guard SchemaV2.isValidRelativeMediaPath(relative) else {
      throw MediaFailure("Invalid media asset path.")
    }
    let mediaRoot = folder.appendingPathComponent("Media").resolvingSymlinksInPath().path
    let targetURL = folder.appendingPathComponent(relative)
    let values = try targetURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
    guard values.isSymbolicLink != true,
          values.isRegularFile == true,
          targetURL.resolvingSymlinksInPath().path.hasPrefix(mediaRoot + "/") else {
      throw MediaFailure("Media asset file is missing, invalid, or outside Media/.")
    }
    return targetURL
  }

  /// Preserve the capture master and publish both source movies as one directory.
  func splitRecordedTake(master: URL, directory: URL) async throws {
    let names = ["screen.mov", "webcam.mov"]
    if names.allSatisfy({ fm.fileExists(atPath: directory.appendingPathComponent($0).path) }) {
      return
    }
    let source = AVURLAsset(url: master)
    let videos = try await source.loadTracks(withMediaType: .video)
    guard videos.count == 2 else { throw MediaFailure("The combined take is missing a video track.") }
    let audio = try await source.loadTracks(withMediaType: .audio)
    let staging = directory.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: staging, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: staging) }
    for (index, name) in names.enumerated() {
      let composition = AVMutableComposition()
      for track in [videos[index]] + (index == 0 ? audio : []) {
        guard let output = composition.addMutableTrack(withMediaType: track.mediaType,
                preferredTrackID: kCMPersistentTrackID_Invalid) else {
          throw MediaFailure("Could not create a source track.")
        }
        let range = try await track.load(.timeRange)
        try output.insertTimeRange(range, of: track, at: range.start)
        if track.mediaType == .video { output.preferredTransform = try await track.load(.preferredTransform) }
      }
      guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
        throw MediaFailure("Could not separate the recorded source tracks.")
      }
      let destination = staging.appendingPathComponent(name)
      export.outputURL = destination
      export.outputFileType = .mov
      await export.export()
      guard export.status == .completed else { throw export.error ?? MediaFailure("Could not save " + name) }
      let saved = AVURLAsset(url: destination)
      guard try await saved.loadTracks(withMediaType: .video).count == 1 else {
        throw MediaFailure("Source movie validation failed.")
      }
    }
    try fm.moveItem(at: staging, to: directory)
  }

  func inspectAsset(
    at url: URL,
    id: String,
    kind: String,
    label: String,
    origin: String,
    relativeMediaPath: String,
    metadata: AssetMetadata? = nil
  ) async throws -> ProjectAsset {
    guard SchemaV2.isValidRelativeMediaPath(relativeMediaPath) else {
      throw MediaFailure("Invalid asset relativeMediaPath.")
    }
    let asset = SchemaV2.mediaAsset(url)
    let length = try await asset.load(.duration)
    guard length.isNumeric, length.seconds >= 0.04, length.seconds < 1e8,
          try await asset.load(.isPlayable) else {
      throw MediaFailure("Asset media is incomplete or unreadable.")
    }
    let videoTracks = try await asset.loadTracks(withMediaType: .video)
    let audioTracks = try await asset.loadTracks(withMediaType: .audio)
    let durationMs = Int64((length.seconds * 1000).rounded(.down))
    guard durationMs > 0 else {
      throw MediaFailure("Asset duration must be positive.")
    }

    var width = 0
    var height = 0
    var fps = 30.0
    if let firstVideo = videoTracks.first {
      let dimensions = try await firstVideo.load(.naturalSize).applying(firstVideo.load(.preferredTransform))
      width = Int(abs(dimensions.width))
      height = Int(abs(dimensions.height))
      let nominal = Double(try await firstVideo.load(.nominalFrameRate))
      if nominal.isFinite && nominal > 0 { fps = nominal }
    }
    guard kind == "audio" || (width > 0 && height > 0) else {
      throw MediaFailure("The asset has no picture.")
    }

    var audioRate = 0.0
    var channels = 0
    if let firstAudio = audioTracks.first,
       let format = try await firstAudio.load(.formatDescriptions).first,
       let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee {
      audioRate = asbd.mSampleRate.isFinite ? asbd.mSampleRate : 0.0
      channels = max(0, Int(asbd.mChannelsPerFrame))
    }

    var tracks: [String: AssetTrackInfo] = [:]
    if kind == "screen_camera", videoTracks.count >= 2 {
      let screenStart = try await videoTracks[0].load(.timeRange).start.seconds
      let cameraStart = try await videoTracks[1].load(.timeRange).start.seconds
      tracks["screen"] = AssetTrackInfo(trackID: videoTracks[0].trackID, offsetSec: screenStart.isFinite ? screenStart : 0)
      tracks["camera"] = AssetTrackInfo(trackID: videoTracks[1].trackID, offsetSec: cameraStart.isFinite ? cameraStart : 0)
    } else if kind == "camera_only", let firstVideo = videoTracks.first {
      let start = try await firstVideo.load(.timeRange).start.seconds
      tracks["camera"] = AssetTrackInfo(trackID: firstVideo.trackID, offsetSec: start.isFinite ? start : 0)
    } else if kind == "screen_only", let firstVideo = videoTracks.first {
      let start = try await firstVideo.load(.timeRange).start.seconds
      tracks["screen"] = AssetTrackInfo(trackID: firstVideo.trackID, offsetSec: start.isFinite ? start : 0)
    } else if let firstVideo = videoTracks.first {
      let start = try await firstVideo.load(.timeRange).start.seconds
      tracks["video"] = AssetTrackInfo(trackID: firstVideo.trackID, offsetSec: start.isFinite ? start : 0)
    }
    if let firstAudio = audioTracks.first {
      let start = try await firstAudio.load(.timeRange).start.seconds
      tracks["audio"] = AssetTrackInfo(trackID: firstAudio.trackID, offsetSec: start.isFinite ? start : 0)
    }

    let safeLabel = SchemaV2.clampUTF8(
      label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Asset" : label.trimmingCharacters(in: .whitespacesAndNewlines),
      maxBytes: SchemaV2.maxLabelBytes
    )
    let result = ProjectAsset(
      id: id,
      kind: kind,
      label: safeLabel,
      relativeMediaPath: relativeMediaPath,
      mediaDurationMs: durationMs,
      width: width,
      height: height,
      fps: fps,
      audioRate: audioRate,
      channels: channels,
      tracks: tracks,
      createdAt: Date().timeIntervalSince1970,
      origin: origin,
      metadata: metadata
    )
    try result.validate()
    return result
  }

  /// Imports files one after another and keeps the good ones. Throws only when none could be used.
  func importAssets(
    _ projectId: String,
    from urls: [URL]
  ) async throws -> (assets: [ProjectAsset], failed: [String]) {
    var assets: [ProjectAsset] = []
    var failed: [String] = []
    var firstError: Error?
    for url in urls {
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      do {
        assets.append(try await importAsset(projectId, from: url))
      } catch {
        failed.append(url.lastPathComponent)
        firstError = firstError ?? error
      }
    }
    if assets.isEmpty, let firstError { throw firstError }
    return (assets, failed)
  }

  func importAsset(
    _ projectId: String,
    from sourceURL: URL,
    origin: String = "imported",
    label: String? = nil,
    prompt: String? = nil,
    scriptBeatRef: String? = nil,
    transcriptRef: String? = nil
  ) async throws -> ProjectAsset {
    guard origin == "imported" || origin == "ai_generated" || origin == "recorded" else {
      throw MediaFailure("Invalid asset origin.")
    }
    let folder = try location(projectId)
    var project = try Self.read(folder)
    guard project.assets.count < SchemaV2.maxAssets else {
      throw MediaFailure("Too many assets (maximum \(SchemaV2.maxAssets)).")
    }
    let ext = sourceURL.pathExtension.lowercased()
    let isImage = SchemaV2.imageExtensions.contains(ext)
    let isAudio = SchemaV2.audioExtensions.contains(ext)
    var imageWidth = 0
    var imageHeight = 0
    if isImage {
      let values = try sourceURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
      guard values.isSymbolicLink != true, values.isRegularFile == true else {
        throw MediaFailure("Choose a regular image file (symlinks are not allowed).")
      }
      let fileSize = Int64(values.fileSize ?? 0)
      guard fileSize > 0, fileSize <= 100_000_000 else {
        throw MediaFailure("Image must be non-empty and under 100 MB.")
      }
      guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
            CGImageSourceGetCount(source) > 0,
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
        throw MediaFailure("Image file is unreadable or unsupported.")
      }
      var w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
      var h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
      let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
      if [5, 6, 7, 8].contains(orientation) { swap(&w, &h) }
      guard w >= 1, h >= 1, w <= 16384, h <= 16384 else {
        throw MediaFailure("Image dimensions must be between 1 and 16384 pixels.")
      }
      imageWidth = w
      imageHeight = h
    } else if isAudio {
      try await validateAudioAsset(at: sourceURL)
    } else {
      _ = try await validateVisualAsset(at: sourceURL)
    }
    let sourceSize = Int64((try sourceURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    let free = try folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
    if let available = free.volumeAvailableCapacityForImportantUsage, available < sourceSize + 50_000_000 {
      throw MediaFailure("Free up disk space before importing this asset.")
    }
    let assetsDir = folder.appendingPathComponent("Media/Assets")
    try fm.createDirectory(at: assetsDir, withIntermediateDirectories: true)
    let resolvedAssetsPath = assetsDir.resolvingSymlinksInPath().path
    let assetId = UUID().uuidString
    let filename = "\(assetId).\(ext)"
    let relativePath = "Media/Assets/\(filename)"
    let tempURL = assetsDir.appendingPathComponent(".\(assetId).tmp.\(ext)")
    let destURL = assetsDir.appendingPathComponent(filename)
    guard destURL.resolvingSymlinksInPath().path.hasPrefix(resolvedAssetsPath + "/") else {
      throw MediaFailure("Invalid asset destination.")
    }
    try? fm.removeItem(at: tempURL)
    do {
      try fm.copyItem(at: sourceURL, to: tempURL)
      try fm.moveItem(at: tempURL, to: destURL)
    } catch {
      try? fm.removeItem(at: tempURL)
      throw error
    }
    do {
      _ = try validateMediaAssetPath(relative: relativePath, in: folder)
      let trimmedLabel = label?.trimmingCharacters(in: .whitespacesAndNewlines)
      let resolvedLabel = (trimmedLabel?.isEmpty == false)
        ? trimmedLabel!
        : sourceURL.deletingPathExtension().lastPathComponent
      let metadata = (prompt != nil || scriptBeatRef != nil || transcriptRef != nil)
        ? AssetMetadata(prompt: prompt, scriptBeatRef: scriptBeatRef, transcriptRef: transcriptRef)
        : nil
      let asset: ProjectAsset
      if isImage {
        asset = ProjectAsset(
          id: assetId,
          kind: "image",
          label: resolvedLabel,
          relativeMediaPath: relativePath,
          mediaDurationMs: 300_000,
          width: imageWidth,
          height: imageHeight,
          fps: 30,
          audioRate: 0,
          channels: 0,
          tracks: [:],
          createdAt: Date().timeIntervalSince1970,
          origin: origin == "ai_generated" ? "ai_generated" : "imported",
          metadata: metadata
        )
      } else {
        let kind = isAudio ? "audio" : origin == "ai_generated" ? "ai_video" : "imported_video"
        asset = try await inspectAsset(
          at: destURL,
          id: assetId,
          kind: kind,
          label: resolvedLabel,
          origin: isAudio && origin == "recorded" ? "imported" : origin,
          relativeMediaPath: relativePath,
          metadata: metadata
        )
      }
      // Another import or an edit may have been saved while this file was read.
      project = try Self.read(folder)
      project.assets.append(asset)
      project.modified = Date().timeIntervalSince1970
      try project.validateV2()
      try Self.write(project, to: folder)
      return asset
    } catch {
      try? fm.removeItem(at: destURL)
      throw error
    }
  }

  func createAiPlaceholder(
    _ projectId: String,
    label: String,
    durationMs: Int64,
    width: Int,
    height: Int,
    prompt: String? = nil,
    scriptBeatRef: String? = nil,
    transcriptRef: String? = nil
  ) throws -> ProjectAsset {
    let folder = try location(projectId)
    var project = try Self.read(folder)
    guard project.assets.count < SchemaV2.maxAssets else {
      throw MediaFailure("Too many assets (maximum \(SchemaV2.maxAssets)).")
    }
    let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
    let metadata = (prompt != nil || scriptBeatRef != nil || transcriptRef != nil)
      ? AssetMetadata(prompt: prompt, scriptBeatRef: scriptBeatRef, transcriptRef: transcriptRef)
      : nil
    let asset = ProjectAsset(
      id: UUID().uuidString,
      kind: "ai_placeholder",
      label: trimmedLabel.isEmpty ? "AI Visual Placeholder" : trimmedLabel,
      relativeMediaPath: nil,
      mediaDurationMs: durationMs,
      width: width,
      height: height,
      fps: 30.0,
      audioRate: 0.0,
      channels: 0,
      tracks: [:],
      createdAt: Date().timeIntervalSince1970,
      origin: "placeholder",
      metadata: metadata
    )
    try asset.validate()
    project.assets.append(asset)
    project.modified = Date().timeIntervalSince1970
    try project.validateV2()
    try Self.write(project, to: folder)
    return asset
  }

  func deleteAsset(_ projectId: String, assetId: String) throws {
    let folder = try location(projectId)
    var project = try Self.read(folder)
    let targetKey = assetId.lowercased()
    guard let index = project.assets.firstIndex(where: { $0.id.lowercased() == targetKey }) else {
      throw MediaFailure("Asset not found.")
    }
    if project.clips.contains(where: { $0.assetId.lowercased() == targetKey }) {
      throw MediaFailure("Cannot delete an asset that is still referenced by timeline clips.")
    }
    let removed = project.assets.remove(at: index)
    project.modified = Date().timeIntervalSince1970
    try project.validateV2()
    try Self.write(project, to: folder)
    // Only delete managed files strictly inside Media/Assets/ (never sources.mov or Visuals/).
    if let relativePath = removed.relativeMediaPath, relativePath.hasPrefix("Media/Assets/") {
      let assetsDir = folder.appendingPathComponent("Media/Assets").resolvingSymlinksInPath().path
      let fileURL = folder.appendingPathComponent(relativePath)
      let values = try? fileURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
      if values?.isSymbolicLink != true,
         values?.isRegularFile == true,
         fileURL.resolvingSymlinksInPath().path.hasPrefix(assetsDir + "/") {
        try? fm.removeItem(at: fileURL)
      }
    }
  }

  func addBackground(_ source: URL) throws -> String {
    guard let image = CGImageSourceCreateWithURL(source as CFURL, nil),
          CGImageSourceGetCount(image) > 0 else { throw MediaFailure("Choose a readable image.") }
    let id = UUID().uuidString
    let target = BackgroundAsset.url(id)
    try fm.createDirectory(at: target.deletingLastPathComponent(),withIntermediateDirectories: true)
    try fm.copyItem(at: source,to: target)
    return id
  }

  func protect(_ destination: URL) throws {
    try prepare()
    let path = destination.resolvingSymlinksInPath().path
    let protected = Array(locations.values) + [support.appendingPathComponent("Recordings")]
    guard !protected.contains(where: { path.hasPrefix($0.resolvingSymlinksInPath().path + "/") }) else {
      throw MediaFailure("Choose a destination outside the original recording and project folders.")
    }
  }

  // MARK: - Phase 11: Project YouTube metadata & custom thumbnails

  static let thumbnailMimeToExt: [String: String] = [
    "image/png": "png",
    "image/jpeg": "jpg",
    "image/webp": "webp",
  ]
  static let maxThumbnailBytes: Int64 = 10 * 1024 * 1024

  func updateProjectMetadata(
    _ id: String,
    name: String?,
    description: String?,
    tags: [String]?
  ) throws -> MovieProject {
    let folder = try location(id)
    var project = try Self.read(folder)
    if let name {
      let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else {
        throw MediaFailure("Project name cannot be empty.")
      }
      project.name = trimmed
    }
    if let description {
      guard description.count <= SchemaV2.maxDescriptionChars,
            description.utf8.count <= SchemaV2.maxDescriptionBytes else {
        throw MediaFailure("Project description exceeds maximum length (\(SchemaV2.maxDescriptionChars) chars / \(SchemaV2.maxDescriptionBytes) UTF-8 bytes).")
      }
      project.description = description
    }
    if let tags {
      project.tags = SchemaV2.normalizeTags(tags)
    }
    try project.validateYouTubeMetadata()
    project.modified = Date().timeIntervalSince1970
    try Self.write(project, to: folder)
    return project
  }

  @discardableResult
  func setPublishTexts(_ id: String, _ texts: PublishTexts?) throws -> MovieProject {
    let folder = try location(id)
    var project = try Self.read(folder)
    project.publishTexts = texts
    project.modified = Date().timeIntervalSince1970
    try Self.write(project, to: folder)
    return project
  }

  func validateThumbnailImage(data: Data, ext: String) throws {
    let normalizedExt = ext.lowercased()
    guard SchemaV2.imageExtensions.contains(normalizedExt) else {
      throw MediaFailure("Unsupported thumbnail image format.")
    }
    guard !data.isEmpty, Int64(data.count) <= Self.maxThumbnailBytes else {
      throw MediaFailure("Thumbnail image must be non-empty and under 10 MB.")
    }
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          CGImageSourceGetCount(source) > 0,
          let sourceType = CGImageSourceGetType(source) as String?,
          let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
      throw MediaFailure("Thumbnail image is unreadable or unsupported.")
    }
    let expectedTypes: Set<String>
    switch normalizedExt {
    case "png": expectedTypes = ["public.png"]
    case "jpg", "jpeg": expectedTypes = ["public.jpeg"]
    case "webp": expectedTypes = ["org.webmproject.webp"]
    default: expectedTypes = []
    }
    guard expectedTypes.contains(sourceType) else {
      throw MediaFailure("Thumbnail image contents do not match the declared \(normalizedExt.uppercased()) format.")
    }
    var w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
    var h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
    let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
    if [5, 6, 7, 8].contains(orientation) { swap(&w, &h) }
    guard (1...8192).contains(w), (1...8192).contains(h) else {
      throw MediaFailure("Thumbnail dimensions must be between 1 and 8192 pixels.")
    }
  }

  func saveProjectThumbnail(
    _ id: String,
    data: Data,
    mimeType: String
  ) throws -> MovieProject {
    guard let ext = Self.thumbnailMimeToExt[mimeType.lowercased()] else {
      throw MediaFailure("Unsupported thumbnail MIME type. Use image/png, image/jpeg, or image/webp.")
    }
    try validateThumbnailImage(data: data, ext: ext)
    let folder = try location(id)
    var project = try Self.read(folder)
    let thumbsDir = folder.appendingPathComponent("Media/Thumbnails")
    try fm.createDirectory(at: thumbsDir, withIntermediateDirectories: true)
    let resolvedThumbsPath = thumbsDir.resolvingSymlinksInPath().path
    let filename = "thumbnail.\(ext)"
    let relativePath = "Media/Thumbnails/\(filename)"
    let destURL = thumbsDir.appendingPathComponent(filename)
    guard destURL.resolvingSymlinksInPath().path.hasPrefix(resolvedThumbsPath + "/") else {
      throw MediaFailure("Invalid thumbnail destination.")
    }
    try data.write(to: destURL, options: .atomic)
    let destValues = try destURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
    guard destValues.isSymbolicLink != true,
          destValues.isRegularFile == true,
          destURL.resolvingSymlinksInPath().path.hasPrefix(resolvedThumbsPath + "/") else {
      try? fm.removeItem(at: destURL)
      throw MediaFailure("Thumbnail destination verification failed.")
    }
    // Remove stale previous thumbnail files in Media/Thumbnails/.
    if let existing = try? fm.contentsOfDirectory(at: thumbsDir, includingPropertiesForKeys: nil) {
      for item in existing where item.lastPathComponent != filename {
        try? fm.removeItem(at: item)
      }
    }
    project.customThumbnailPath = relativePath
    project.modified = Date().timeIntervalSince1970
    try project.validateYouTubeMetadata()
    try Self.write(project, to: folder)
    return project
  }

  /// Uses an image of the project as its thumbnail, byte for byte.
  func saveProjectThumbnail(_ id: String, fromAsset assetId: String) throws -> MovieProject {
    let folder = try location(id)
    guard let asset = try Self.read(folder).assets.first(where: { $0.id.lowercased() == assetId.lowercased() }) else {
      throw MediaFailure("Asset not found.")
    }
    guard asset.kind == "image", let path = asset.relativeMediaPath else {
      throw MediaFailure("This asset is not an image. Choose a PNG, JPEG or WebP asset.")
    }
    let url = try validateMediaAssetPath(relative: path, in: folder)
    guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, Int64(size) <= Self.maxThumbnailBytes else {
      throw MediaFailure("The image is over 10 MB, which is too large for a thumbnail.")
    }
    let ext = url.pathExtension.lowercased()
    guard let mimeType = Self.thumbnailMimeToExt.first(where: { $0.value == (ext == "jpeg" ? "jpg" : ext) })?.key else {
      throw MediaFailure("Unsupported thumbnail image format.")
    }
    return try saveProjectThumbnail(id, data: Data(contentsOf: url), mimeType: mimeType)
  }

  func clearProjectThumbnail(_ id: String) throws -> MovieProject {
    let folder = try location(id)
    var project = try Self.read(folder)
    let previous = project.customThumbnailPath
    project.customThumbnailPath = nil
    project.modified = Date().timeIntervalSince1970
    try Self.write(project, to: folder)
    if let previous, SchemaV2.isValidThumbnailRelativePath(previous) {
      let thumbsDir = folder.appendingPathComponent("Media/Thumbnails").resolvingSymlinksInPath().path
      let fileURL = folder.appendingPathComponent(previous)
      let values = try? fileURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
      if values?.isSymbolicLink != true,
         values?.isRegularFile == true,
         fileURL.resolvingSymlinksInPath().path.hasPrefix(thumbsDir + "/") {
        try? fm.removeItem(at: fileURL)
      }
    }
    return project
  }

  /// The project's video on YouTube. It has its own file, so the edit and its versions stay untouched,
  /// and a duplicated project starts without it.
  struct YouTubeRecord: Codable, Equatable {
    var version = 1
    var videoId: String
    var channel: String?
    /// YouTube's word: private, unlisted or public. With `publishAtMs`, private until then.
    var visibility: String?
    var publishAtMs: Int64?
    var uploadedMs: Int64?
  }

  func youTubeRecord(_ id: String) throws -> YouTubeRecord? {
    let url = try location(id).appendingPathComponent("youtube.json")
    guard let data = try? Data(contentsOf: url) else { return nil }
    return try? JSONDecoder().decode(YouTubeRecord.self, from: data)
  }

  func saveYouTubeRecord(_ record: YouTubeRecord?, for id: String) throws {
    let url = try location(id).appendingPathComponent("youtube.json")
    if let record {
      try JSONEncoder().encode(record).write(to: url, options: .atomic)
    } else if fm.fileExists(atPath: url.path) {
      try fm.removeItem(at: url)
    }
  }

  /// Takes over what YouTube says now, for every project that keeps the link of this video.
  func updateYouTubeRecords(of videoId: String, visibility: String?, publishAtMs: Int64?) {
    for id in youTubeProjects()[videoId] ?? [] {
      guard let old = try? youTubeRecord(id) else { continue }
      var new = old
      new.visibility = visibility
      new.publishAtMs = publishAtMs
      if new != old { try? saveYouTubeRecord(new, for: id) }
    }
  }

  /// The projects that keep the link of each video.
  func youTubeProjects() -> [String: [String]] {
    locations.keys.sorted().reduce(into: [:]) { found, id in
      if let record = try? youTubeRecord(id) { found[record.videoId, default: []].append(id) }
    }
  }

  /// The project's Reel. Kept like the video on YouTube, in its own file.
  struct InstagramRecord: Codable, Equatable {
    var version = 1
    var url: String?
    var username: String?
    var publishedMs: Int64?
  }

  func instagramRecord(_ id: String) throws -> InstagramRecord? {
    let url = try location(id).appendingPathComponent("instagram.json")
    guard let data = try? Data(contentsOf: url) else { return nil }
    return try? JSONDecoder().decode(InstagramRecord.self, from: data)
  }

  func saveInstagramRecord(_ record: InstagramRecord?, for id: String) throws {
    let url = try location(id).appendingPathComponent("instagram.json")
    if let record {
      try JSONEncoder().encode(record).write(to: url, options: .atomic)
    } else if fm.fileExists(atPath: url.path) {
      try fm.removeItem(at: url)
    }
  }

  /// The project's post on LinkedIn. Kept like the video on YouTube, in its own file.
  struct LinkedInRecord: Codable, Equatable {
    var version = 1
    var url: String?
    var name: String?
    var publishedMs: Int64?
  }

  func linkedInRecord(_ id: String) throws -> LinkedInRecord? {
    let url = try location(id).appendingPathComponent("linkedin.json")
    guard let data = try? Data(contentsOf: url) else { return nil }
    return try? JSONDecoder().decode(LinkedInRecord.self, from: data)
  }

  func saveLinkedInRecord(_ record: LinkedInRecord?, for id: String) throws {
    let url = try location(id).appendingPathComponent("linkedin.json")
    if let record {
      try JSONEncoder().encode(record).write(to: url, options: .atomic)
    } else if fm.fileExists(atPath: url.path) {
      try fm.removeItem(at: url)
    }
  }

  func projectThumbnailURL(_ id: String) throws -> URL? {
    let folder = try location(id)
    let project = try Self.read(folder)
    guard let relative = project.customThumbnailPath,
          SchemaV2.isValidThumbnailRelativePath(relative) else {
      return nil
    }
    let thumbsDir = folder.appendingPathComponent("Media/Thumbnails").resolvingSymlinksInPath().path
    let fileURL = folder.appendingPathComponent(relative)
    guard fm.isReadableFile(atPath: fileURL.path) else { return nil }
    let values = try? fileURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
    guard values?.isSymbolicLink != true,
          values?.isRegularFile == true,
          fileURL.resolvingSymlinksInPath().path.hasPrefix(thumbsDir + "/") else {
      return nil
    }
    return fileURL
  }
}
