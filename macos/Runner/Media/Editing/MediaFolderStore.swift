import AppKit

/// Access to an approved folder. The sandbox permission ends when this object is released.
final class FolderAccess: @unchecked Sendable {
  let url: URL
  private let scoped: Bool

  init(_ url: URL) {
    self.url = url
    scoped = url.startAccessingSecurityScopedResource()
  }

  deinit { if scoped { url.stopAccessingSecurityScopedResource() } }
}

/// The two folders the user approved: one to import media from and one to export to.
/// They are kept as security-scoped bookmarks, and only their names leave the app.
struct MediaFolderStore: @unchecked Sendable {
  static let maxFiles = 500
  static let maxDepth = 3
  /// Stops the search in a very large folder, such as a whole disk.
  private static let maxVisited = 20_000

  private let defaults: UserDefaults
  init(defaults: UserDefaults = .standard) { self.defaults = defaults }

  private func key(_ folder: MediaFolder) -> String {
    folder == .imports ? "importFolder" : "exportFolder"
  }

  @MainActor func choose(_ folder: MediaFolder) async throws -> MediaFolderInfo? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.allowsMultipleSelection = false
    panel.canCreateDirectories = folder == .exports
    panel.prompt = "Allow"
    panel.message = folder == .imports
      ? "RECedit may import media from this folder."
      : "RECedit may save exported videos in this folder."
    guard await panel.begin() == .OK, let url = panel.url else { return nil }
    try await save(folder, url)
    return await info(folder)
  }

  func save(_ folder: MediaFolder, _ url: URL) async throws {
    let access = FolderAccess(url)
    try store(folder, access)
  }

  private func store(_ folder: MediaFolder, _ access: FolderAccess) throws {
    let bookmark = try access.url.bookmarkData(options: .withSecurityScope)
    defaults.set(["bookmark": bookmark, "name": access.url.lastPathComponent], forKey: key(folder))
  }

  func forget(_ folder: MediaFolder) { defaults.removeObject(forKey: key(folder)) }

  /// Nil when no folder was chosen. A folder that is offline or deleted is not available.
  func info(_ folder: MediaFolder) async -> MediaFolderInfo? {
    guard let saved = defaults.dictionary(forKey: key(folder)) else { return nil }
    if let access = try? await open(folder) {
      return MediaFolderInfo(name: access.url.lastPathComponent, available: true)
    }
    return MediaFolderInfo(name: saved["name"] as? String ?? "Folder", available: false)
  }

  func open(_ folder: MediaFolder) async throws -> FolderAccess {
    let kind = folder == .imports ? "import" : "export"
    guard let bookmark = defaults.dictionary(forKey: key(folder))?["bookmark"] as? Data else {
      throw MediaFailure("Choose an \(kind) folder in RECedit first.")
    }
    let missing = MediaFailure("The \(kind) folder is not available. Reconnect its drive or choose it again.")
    var stale = false
    guard let url = try? URL(resolvingBookmarkData: bookmark,
                             options: [.withSecurityScope, .withoutUI, .withoutMounting],
                             relativeTo: nil, bookmarkDataIsStale: &stale),
          !url.pathComponents.contains(".Trash") else { throw missing }
    let access = FolderAccess(url)
    let fm = FileManager.default
    var isDirectory: ObjCBool = false
    guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue,
          folder == .imports ? fm.isReadableFile(atPath: url.path) : fm.isWritableFile(atPath: url.path) else {
      throw missing
    }
    if stale { try? store(folder, access) }
    return access
  }

  static func kind(_ path: String) -> String? {
    let ext = (path as NSString).pathExtension.lowercased()
    if SchemaV2.videoExtensions.contains(ext) { return "video" }
    if SchemaV2.audioExtensions.contains(ext) { return "audio" }
    return SchemaV2.imageExtensions.contains(ext) ? "image" : nil
  }

  /// Media in the folder and up to three folders below it, newest first.
  static func files(in root: URL) -> [FolderFile] {
    let keys: Set<URLResourceKey> = [
      .isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey,
    ]
    guard let items = FileManager.default.enumerator(
      at: root, includingPropertiesForKeys: Array(keys),
      options: [.skipsHiddenFiles, .skipsPackageDescendants, .producesRelativePathURLs]
    ) else { return [] }
    var result: [FolderFile] = []
    var visited = 0
    for case let url as URL in items {
      visited += 1
      if visited > maxVisited { break }
      guard let values = try? url.resourceValues(forKeys: keys) else { continue }
      if values.isDirectory == true {
        if items.level > maxDepth { items.skipDescendants() }
        continue
      }
      let path = url.relativePath
      guard values.isRegularFile == true, values.isSymbolicLink != true,
            isSafe(path), let kind = kind(path) else { continue }
      result.append(FolderFile(
        path: path,
        kind: kind,
        bytes: Int64(values.fileSize ?? 0),
        modifiedMs: Int64((values.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000)
      ))
    }
    result.sort { $0.modifiedMs == $1.modifiedMs ? $0.path < $1.path : $0.modifiedMs > $1.modifiedMs }
    return Array(result.prefix(maxFiles))
  }

  /// Plain names separated by "/". Hidden names are refused, which covers "." and "..".
  private static func isSafe(_ path: String) -> Bool {
    !path.contains("\\") && !path.contains("\0")
      && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && !$0.hasPrefix(".") }
  }

  /// Finds a file from its relative path and never leaves the folder.
  static func resolve(_ path: String, in root: URL) throws -> URL {
    let refused = MediaFailure("The file must be inside the approved import folder. Use a path from the folder's file list.")
    guard isSafe(path) else { throw refused }
    var url = root.resolvingSymlinksInPath()
    let base = url.path
    for part in path.split(separator: "/") {
      url.appendPathComponent(String(part))
      guard let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey]) else {
        throw MediaFailure("The file is not in the import folder.")
      }
      guard values.isSymbolicLink != true else { throw refused }
    }
    guard url.resolvingSymlinksInPath().path.hasPrefix(base == "/" ? base : base + "/") else { throw refused }
    guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
      throw MediaFailure("Choose a file, not a folder.")
    }
    return url
  }

  /// A name that is safe to use as a file name, without extension.
  static func fileName(_ name: String) -> String {
    let unsafe = CharacterSet(charactersIn: "/\\:").union(.controlCharacters).union(.newlines)
    var result = name.components(separatedBy: unsafe).joined(separator: "-")
    if result.lowercased().hasSuffix(".mp4") { result.removeLast(4) }
    let edges = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "."))
    result = SchemaV2.clampUTF8(result.trimmingCharacters(in: edges), maxBytes: 200)
    return result.isEmpty ? "Export" : result
  }

  /// Moves a finished file into place as "name.mp4", "name 2.mp4" and so on. Never replaces a file.
  static func moveWithoutReplacing(_ file: URL, to destination: URL) throws -> URL {
    let folder = destination.deletingLastPathComponent()
    let name = destination.deletingPathExtension().lastPathComponent
    for number in 1...10_000 {
      let suffix = number == 1 ? "" : " \(number)"
      let target = folder.appendingPathComponent("\(name)\(suffix).\(destination.pathExtension)")
      do {
        try FileManager.default.moveItem(at: file, to: target)
        return target
      } catch CocoaError.fileWriteFileExists { continue }
    }
    throw MediaFailure("The export folder has too many files with this name.")
  }
}
