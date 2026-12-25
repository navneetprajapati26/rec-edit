import AppKit
import AVFoundation

actor ProjectStorageService {
  static let shared = ProjectStorageService()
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
              source: URL? = nil) throws -> (MovieProject, URL) {
    let library = try root ?? activeRoot()
    let free = try library.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
    if let bytes = free.volumeAvailableCapacityForImportantUsage, bytes < 50_000_000 {
      throw MediaFailure("Free up disk space before creating a project.")
    }
    var project = MovieProject(name: Date().formatted(date: .abbreviated, time: .standard))
    project.edit.layout = layout
    project.initialLayout = layout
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
      "duration": p.editedDuration, "flat": p.flattened, "trash": trash, "status": status]
    return String(decoding: try JSONSerialization.data(withJSONObject: fields), as: UTF8.self)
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
