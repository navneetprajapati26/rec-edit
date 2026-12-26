import AppKit
import AVFoundation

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
    support = base ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("FrameCast")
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
      for folder in folders(root) + folders(root.appendingPathComponent(".FrameCastTrash")) {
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
    let url = folder.appendingPathComponent("project.json")
    let encoded = try JSONEncoder().encode(project)
    _ = try MovieProject.decode(encoded)
    if let old = try? Data(contentsOf: url), let valid = try? MovieProject.decode(old), valid.id == project.id {
      try old.write(to: folder.appendingPathComponent("Backups/previous.json"), options: .atomic)
    }
    try encoded.write(to: url, options: .atomic)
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
        for folder in folders(trash ? root.appendingPathComponent(".FrameCastTrash") : root) {
          let id = folder.lastPathComponent
          guard visited.insert(id).inserted else { continue }
          locations[id] = folder
          do {
            let project = try Self.read(folder)
            if let name = project.legacy { imported.insert(name) }
            let missing = !fm.isReadableFile(atPath: folder.appendingPathComponent(project.media).path)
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
    let bytes = try? location(p.id).appendingPathComponent(p.media).resourceValues(forKeys:[.fileSizeKey]).fileSize
    let fields: [String: Any] = ["width":p.width,"height":p.height,"bytes":bytes ?? 0,"id": p.id, "name": p.name, "created": p.created, "modified": p.modified,
      "duration": p.editedDuration, "flat": p.flattened, "trash": trash, "status": status,
      "recordingMode": p.recordingMode ?? "screen_camera",
      "hasScript": !(p.script?.text.isEmpty ?? true)]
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
    try edit.validate(project.duration)
    let folder = try location(id)
    project.edit = edit
    project.editedDuration = edit.duration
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
    let trashed = folder.deletingLastPathComponent().lastPathComponent == ".FrameCastTrash"
    let root = trashed ? folder.deletingLastPathComponent().deletingLastPathComponent() : folder.deletingLastPathComponent()
    if action == .reveal { return folder.path }
    if action == .recover {
      if (try? Self.read(folder)) == nil {
        let current = try? JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("project.json"))) as? [String: Any]
        if let version = current?["version"] as? Int, version > 1 { throw MediaFailure("Newer project version. Update FrameCast.") }
        let data = try Data(contentsOf: folder.appendingPathComponent("Backups/previous.json"))
        let backup = try MovieProject.decode(data)
        guard backup.id == id else { throw MediaFailure("Backup does not match this project.") }
        try Self.write(backup, to: folder)
      }
      _ = try await finalize(id)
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
      for path in ["Media","Backups","Cache"] {
        try fm.createDirectory(at: destination.appendingPathComponent(path), withIntermediateDirectories: true)
      }
      try fm.copyItem(at: original, to: destination.appendingPathComponent(project.media))
      let visualsSource = folder.appendingPathComponent("Media/Visuals")
      var isDirectory: ObjCBool = false
      if fm.fileExists(atPath: visualsSource.path, isDirectory: &isDirectory), isDirectory.boolValue {
        try fm.copyItem(at: visualsSource, to: destination.appendingPathComponent("Media/Visuals"))
      }
      try Self.write(project, to: destination)
      locations[project.id] = destination
    case .trash, .restore:
      guard trashed == (action == .restore) else { throw MediaFailure("Refresh the library first.") }
      let parent = trashed ? root : root.appendingPathComponent(".FrameCastTrash")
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
}
