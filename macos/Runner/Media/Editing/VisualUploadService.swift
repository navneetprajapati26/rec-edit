import Foundation

actor VisualUploadService {
  static let maxUploadBytes: Int64 = 50 * 1024 * 1024
  static let maxThumbnailBytes: Int64 = 10 * 1024 * 1024
  static let maxChunkBytes = 65_536
  static let maxConcurrentSessions = 4
  static let sessionTTL: TimeInterval = 15 * 60
  static let mimeToExt: [String: String] = [
    "video/mp4": "mp4",
    "video/quicktime": "mov",
    "video/x-m4v": "m4v",
    "audio/mp4": "m4a",
    "audio/mpeg": "mp3",
    "audio/wav": "wav",
  ]
  static let thumbnailMimeToExt: [String: String] = [
    "image/png": "png",
    "image/jpeg": "jpg",
    "image/webp": "webp",
  ]

  private static let allowedOrigins = Set(["ai_generated", "imported"])
  private static let minFreeDiskHeadroom: Int64 = 50_000_000

  private struct Session {
    let id: String
    let projectId: String
    let ext: String
    let label: String
    let expectedBytes: Int64
    var bytesWritten: Int64
    let stagingURL: URL
    let resolvedUploadsPath: String
    var lastActivity: Date
  }

  private struct ThumbnailSession {
    let id: String
    let projectId: String
    let mimeType: String
    let ext: String
    let expectedBytes: Int64
    var bytesWritten: Int64
    let stagingURL: URL
    let resolvedUploadsPath: String
    var lastActivity: Date
  }

  private let fm = FileManager.default
  private let storage: ProjectStorageService
  private var sessions: [String: Session] = [:]
  private var thumbnailSessions: [String: ThumbnailSession] = [:]

  init(storage: ProjectStorageService = .shared) {
    self.storage = storage
  }

  private func pruneExpired(now: Date = Date()) {
    let expiredIds = sessions.compactMap { id, session in
      now.timeIntervalSince(session.lastActivity) > Self.sessionTTL ? id : nil
    }
    for id in expiredIds {
      if let session = sessions.removeValue(forKey: id) {
        try? fm.removeItem(at: session.stagingURL)
      }
    }
    let expiredThumbIds = thumbnailSessions.compactMap { id, session in
      now.timeIntervalSince(session.lastActivity) > Self.sessionTTL ? id : nil
    }
    for id in expiredThumbIds {
      if let session = thumbnailSessions.removeValue(forKey: id) {
        try? fm.removeItem(at: session.stagingURL)
      }
    }
  }

  func begin(projectId: String, mimeType: String, expectedBytes: Int64, label: String?) async throws -> String {
    pruneExpired()
    guard sessions.count < Self.maxConcurrentSessions else {
      throw MediaFailure("Too many concurrent visual uploads (maximum \(Self.maxConcurrentSessions)).")
    }
    guard let ext = Self.mimeToExt[mimeType] else {
      throw MediaFailure("Unsupported visual upload MIME type. Use video/mp4, video/quicktime, video/x-m4v, audio/mp4, audio/mpeg, or audio/wav.")
    }
    guard expectedBytes > 0, expectedBytes <= Self.maxUploadBytes else {
      throw MediaFailure("Visual upload size must be between 1 byte and 50 MB.")
    }
    let trimmedLabel = label?.trimmingCharacters(in: .whitespacesAndNewlines)
    let resolvedLabel = (trimmedLabel?.isEmpty == false) ? trimmedLabel! : "Uploaded Visual"
    guard resolvedLabel.utf8.count <= 500 else {
      throw MediaFailure("Visual clip label is too long.")
    }

    let folder = try await storage.location(projectId)
    let free = try folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
    if let available = free.volumeAvailableCapacityForImportantUsage,
       available < expectedBytes + Self.minFreeDiskHeadroom {
      throw MediaFailure("Free up disk space before uploading this visual clip.")
    }

    let uploadsDir = folder.appendingPathComponent("Cache/Uploads")
    try fm.createDirectory(at: uploadsDir, withIntermediateDirectories: true)
    let resolvedUploadsPath = uploadsDir.resolvingSymlinksInPath().path

    let uploadId = UUID().uuidString
    let stagingURL = uploadsDir.appendingPathComponent("\(uploadId).\(ext)")
    guard stagingURL.resolvingSymlinksInPath().path.hasPrefix(resolvedUploadsPath + "/") else {
      throw MediaFailure("Invalid upload staging destination.")
    }
    guard fm.createFile(atPath: stagingURL.path, contents: Data()) else {
      throw MediaFailure("Failed to create upload staging file.")
    }

    sessions[uploadId] = Session(
      id: uploadId,
      projectId: projectId,
      ext: ext,
      label: resolvedLabel,
      expectedBytes: expectedBytes,
      bytesWritten: 0,
      stagingURL: stagingURL,
      resolvedUploadsPath: resolvedUploadsPath,
      lastActivity: Date()
    )
    return uploadId
  }

  func append(uploadId: String, offset: Int64, data: Data) async throws -> Int64 {
    pruneExpired()
    guard var session = sessions[uploadId] else {
      throw MediaFailure("Upload session not found or expired.")
    }
    guard offset == session.bytesWritten else {
      throw MediaFailure("Upload chunk offset mismatch: expected \(session.bytesWritten), got \(offset).")
    }
    guard !data.isEmpty, data.count <= Self.maxChunkBytes else {
      throw MediaFailure("Upload chunk size must be between 1 byte and \(Self.maxChunkBytes) bytes.")
    }
    let nextBytes = session.bytesWritten + Int64(data.count)
    guard nextBytes <= session.expectedBytes else {
      throw MediaFailure("Upload chunk exceeds declared size of \(session.expectedBytes) bytes.")
    }
    let values = try session.stagingURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
    guard values.isSymbolicLink != true,
          values.isRegularFile == true,
          session.stagingURL.resolvingSymlinksInPath().path.hasPrefix(session.resolvedUploadsPath + "/") else {
      throw MediaFailure("Upload staging file verification failed.")
    }

    let handle = try FileHandle(forWritingTo: session.stagingURL)
    defer { try? handle.close() }
    try handle.seekToEnd()
    try handle.write(contentsOf: data)

    session.bytesWritten = nextBytes
    session.lastActivity = Date()
    sessions[uploadId] = session
    return nextBytes
  }

  func commit(
    uploadId: String,
    origin: String,
    prompt: String?,
    transcriptRef: String?,
    expectedProjectId: String? = nil
  ) async throws -> VisualClip {
    pruneExpired()
    guard let existing = sessions[uploadId] else {
      throw MediaFailure("Upload session not found or expired.")
    }
    if let expectedProjectId, existing.projectId != expectedProjectId {
      throw MediaFailure("Upload session does not belong to the active project.")
    }
    guard let session = sessions.removeValue(forKey: uploadId) else {
      throw MediaFailure("Upload session not found or expired.")
    }
    defer { try? fm.removeItem(at: session.stagingURL) }

    guard session.bytesWritten == session.expectedBytes else {
      throw MediaFailure("Upload incomplete: expected \(session.expectedBytes) bytes, received \(session.bytesWritten).")
    }
    guard Self.allowedOrigins.contains(origin) else {
      throw MediaFailure("Invalid visual clip origin.")
    }
    let stagingValues = try session.stagingURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
    guard stagingValues.isSymbolicLink != true,
          stagingValues.isRegularFile == true,
          Int64(stagingValues.fileSize ?? 0) == session.expectedBytes,
          session.stagingURL.resolvingSymlinksInPath().path.hasPrefix(session.resolvedUploadsPath + "/") else {
      throw MediaFailure("Upload staging file verification failed.")
    }

    let durationMs = try await storage.validateVisualAsset(at: session.stagingURL)
    let (project, _) = try await storage.load(session.projectId)
    guard project.duration > 0 else {
      throw MediaFailure("Project media is not ready.")
    }
    let folder = try await storage.location(session.projectId)
    let visualsDir = folder.appendingPathComponent("Media/Visuals")
    try fm.createDirectory(at: visualsDir, withIntermediateDirectories: true)
    let resolvedVisualsPath = visualsDir.resolvingSymlinksInPath().path

    let clipId = UUID().uuidString
    let filename = "\(clipId).\(session.ext)"
    let relativePath = "Media/Visuals/\(filename)"
    let destURL = visualsDir.appendingPathComponent(filename)
    guard destURL.resolvingSymlinksInPath().path.hasPrefix(resolvedVisualsPath + "/") else {
      throw MediaFailure("Invalid visual clip destination.")
    }

    var committed = false
    defer {
      if !committed {
        try? fm.removeItem(at: destURL)
      }
    }

    do {
      try fm.moveItem(at: session.stagingURL, to: destURL)
    } catch {
      try fm.copyItem(at: session.stagingURL, to: destURL)
    }

    let destValues = try destURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
    guard destValues.isSymbolicLink != true,
          destValues.isRegularFile == true,
          destURL.resolvingSymlinksInPath().path.hasPrefix(resolvedVisualsPath + "/") else {
      throw MediaFailure("Visual clip destination verification failed.")
    }

    let clip = VisualClip(
      id: clipId,
      label: session.label,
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
    committed = true
    return clip
  }

  /// Commits a staged upload directly into `Media/Assets/<assetId>.<ext>`, registers
  /// a `ProjectAsset` in `project.assets`, and optionally replaces an existing timeline
  /// clip (e.g. an `ai_placeholder` slot). Works even on empty v2 projects (`duration == 0`).
  func commitAsAsset(
    uploadId: String,
    origin: String,
    prompt: String?,
    scriptBeatRef: String?,
    transcriptRef: String?,
    replaceClipId: String? = nil,
    expectedProjectId: String? = nil
  ) async throws -> (asset: ProjectAsset, replacedClip: TimelineClip?, project: MovieProject) {
    pruneExpired()
    guard let existing = sessions[uploadId] else {
      throw MediaFailure("Upload session not found or expired.")
    }
    if let expectedProjectId, existing.projectId != expectedProjectId {
      throw MediaFailure("Upload session does not belong to the active project.")
    }
    guard let session = sessions.removeValue(forKey: uploadId) else {
      throw MediaFailure("Upload session not found or expired.")
    }
    defer { try? fm.removeItem(at: session.stagingURL) }

    guard session.bytesWritten == session.expectedBytes else {
      throw MediaFailure("Upload incomplete: expected \(session.expectedBytes) bytes, received \(session.bytesWritten).")
    }
    guard Self.allowedOrigins.contains(origin) else {
      throw MediaFailure("Invalid asset origin.")
    }
    let stagingValues = try session.stagingURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
    guard stagingValues.isSymbolicLink != true,
          stagingValues.isRegularFile == true,
          Int64(stagingValues.fileSize ?? 0) == session.expectedBytes,
          session.stagingURL.resolvingSymlinksInPath().path.hasPrefix(session.resolvedUploadsPath + "/") else {
      throw MediaFailure("Upload staging file verification failed.")
    }

    let isAudio = SchemaV2.audioExtensions.contains(session.ext)
    if isAudio {
      try await storage.validateAudioAsset(at: session.stagingURL)
    } else {
      _ = try await storage.validateVisualAsset(at: session.stagingURL)
    }
    let folder = try await storage.location(session.projectId)
    var project = try ProjectStorageService.read(folder)
    guard project.assets.count < SchemaV2.maxAssets else {
      throw MediaFailure("Too many assets (maximum \(SchemaV2.maxAssets)).")
    }

    let assetsDir = folder.appendingPathComponent("Media/Assets")
    try fm.createDirectory(at: assetsDir, withIntermediateDirectories: true)
    let resolvedAssetsPath = assetsDir.resolvingSymlinksInPath().path

    let assetId = UUID().uuidString
    let filename = "\(assetId).\(session.ext)"
    let relativePath = "Media/Assets/\(filename)"
    let destURL = assetsDir.appendingPathComponent(filename)
    guard destURL.resolvingSymlinksInPath().path.hasPrefix(resolvedAssetsPath + "/") else {
      throw MediaFailure("Invalid asset destination.")
    }

    var committed = false
    defer {
      if !committed {
        try? fm.removeItem(at: destURL)
      }
    }

    do {
      try fm.moveItem(at: session.stagingURL, to: destURL)
    } catch {
      try fm.copyItem(at: session.stagingURL, to: destURL)
    }

    let destValues = try destURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
    guard destValues.isSymbolicLink != true,
          destValues.isRegularFile == true,
          destURL.resolvingSymlinksInPath().path.hasPrefix(resolvedAssetsPath + "/") else {
      throw MediaFailure("Asset destination verification failed.")
    }

    let kind = isAudio ? "audio" : origin == "ai_generated" ? "ai_video" : "imported_video"
    let metadata = (prompt != nil || scriptBeatRef != nil || transcriptRef != nil)
      ? AssetMetadata(prompt: prompt, scriptBeatRef: scriptBeatRef, transcriptRef: transcriptRef)
      : nil
    let asset = try await storage.inspectAsset(
      at: destURL,
      id: assetId,
      kind: kind,
      label: session.label,
      origin: origin,
      relativeMediaPath: relativePath,
      metadata: metadata
    )

    // Another import or an edit may have been saved while this file was read.
    project = try ProjectStorageService.read(folder)
    project.assets.append(asset)
    var replacedClip: TimelineClip?
    if let replaceClipId {
      let targetKey = replaceClipId.lowercased()
      guard let index = project.clips.firstIndex(where: { $0.id.lowercased() == targetKey }) else {
        throw MediaFailure("Clip to replace was not found on the timeline.")
      }
      var clip = project.clips[index]
      guard !isAudio || clip.isAudio else {
        throw MediaFailure("An audio file can only replace a clip on an audio track.")
      }
      let slotDuration = max(1, clip.timelineEndMs - clip.timelineStartMs)
      clip.assetId = asset.id
      clip.placeholder = false
      clip.sourceStartMs = 0
      clip.sourceEndMs = asset.mediaDurationMs
      clip.timelineEndMs = clip.timelineStartMs + min(slotDuration, asset.mediaDurationMs)
      project.clips[index] = clip
      replacedClip = clip
    }

    try project.validateV2()
    try await storage.saveProject(project, id: project.id)
    let saved = try ProjectStorageService.read(folder)
    committed = true
    return (asset, replacedClip, saved)
  }

  func abort(uploadId: String) async {
    pruneExpired()
    if let session = sessions.removeValue(forKey: uploadId) {
      try? fm.removeItem(at: session.stagingURL)
    }
  }

  func abortAll(for projectId: String) async {
    let ids = sessions.compactMap { id, session in
      session.projectId == projectId ? id : nil
    }
    for id in ids {
      if let session = sessions.removeValue(forKey: id) {
        try? fm.removeItem(at: session.stagingURL)
      }
    }
    let thumbIds = thumbnailSessions.compactMap { id, session in
      session.projectId == projectId ? id : nil
    }
    for id in thumbIds {
      if let session = thumbnailSessions.removeValue(forKey: id) {
        try? fm.removeItem(at: session.stagingURL)
      }
    }
  }

  // MARK: - Phase 11: Bounded thumbnail upload sessions

  func beginThumbnail(projectId: String, mimeType: String, expectedBytes: Int64) async throws -> String {
    pruneExpired()
    guard thumbnailSessions.count < Self.maxConcurrentSessions else {
      throw MediaFailure("Too many concurrent thumbnail uploads (maximum \(Self.maxConcurrentSessions)).")
    }
    let normalizedMime = mimeType.lowercased()
    guard let ext = Self.thumbnailMimeToExt[normalizedMime] else {
      throw MediaFailure("Unsupported thumbnail MIME type. Use image/png, image/jpeg, or image/webp.")
    }
    guard expectedBytes > 0, expectedBytes <= Self.maxThumbnailBytes else {
      throw MediaFailure("Thumbnail upload size must be between 1 byte and 10 MB.")
    }
    let folder = try await storage.location(projectId)
    let free = try folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
    if let available = free.volumeAvailableCapacityForImportantUsage,
       available < expectedBytes + Self.minFreeDiskHeadroom {
      throw MediaFailure("Free up disk space before uploading this thumbnail.")
    }
    let uploadsDir = folder.appendingPathComponent("Cache/Uploads")
    try fm.createDirectory(at: uploadsDir, withIntermediateDirectories: true)
    let resolvedUploadsPath = uploadsDir.resolvingSymlinksInPath().path

    let uploadId = UUID().uuidString
    let stagingURL = uploadsDir.appendingPathComponent("thumb-\(uploadId).\(ext)")
    guard stagingURL.resolvingSymlinksInPath().path.hasPrefix(resolvedUploadsPath + "/") else {
      throw MediaFailure("Invalid thumbnail upload staging destination.")
    }
    guard fm.createFile(atPath: stagingURL.path, contents: Data()) else {
      throw MediaFailure("Failed to create thumbnail upload staging file.")
    }

    thumbnailSessions[uploadId] = ThumbnailSession(
      id: uploadId,
      projectId: projectId,
      mimeType: normalizedMime,
      ext: ext,
      expectedBytes: expectedBytes,
      bytesWritten: 0,
      stagingURL: stagingURL,
      resolvedUploadsPath: resolvedUploadsPath,
      lastActivity: Date()
    )
    return uploadId
  }

  func appendThumbnail(uploadId: String, offset: Int64, data: Data) async throws -> Int64 {
    pruneExpired()
    guard var session = thumbnailSessions[uploadId] else {
      throw MediaFailure("Thumbnail upload session not found or expired.")
    }
    guard offset == session.bytesWritten else {
      throw MediaFailure("Thumbnail upload chunk offset mismatch: expected \(session.bytesWritten), got \(offset).")
    }
    guard !data.isEmpty, data.count <= Self.maxChunkBytes else {
      throw MediaFailure("Thumbnail upload chunk size must be between 1 byte and \(Self.maxChunkBytes) bytes.")
    }
    let nextBytes = session.bytesWritten + Int64(data.count)
    guard nextBytes <= session.expectedBytes else {
      throw MediaFailure("Thumbnail upload chunk exceeds declared size of \(session.expectedBytes) bytes.")
    }
    let values = try session.stagingURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
    guard values.isSymbolicLink != true,
          values.isRegularFile == true,
          session.stagingURL.resolvingSymlinksInPath().path.hasPrefix(session.resolvedUploadsPath + "/") else {
      throw MediaFailure("Thumbnail upload staging file verification failed.")
    }

    let handle = try FileHandle(forWritingTo: session.stagingURL)
    defer { try? handle.close() }
    try handle.seekToEnd()
    try handle.write(contentsOf: data)

    session.bytesWritten = nextBytes
    session.lastActivity = Date()
    thumbnailSessions[uploadId] = session
    return nextBytes
  }

  func commitThumbnail(uploadId: String, expectedProjectId: String? = nil) async throws -> MovieProject {
    pruneExpired()
    guard let existing = thumbnailSessions[uploadId] else {
      throw MediaFailure("Thumbnail upload session not found or expired.")
    }
    if let expectedProjectId, existing.projectId != expectedProjectId {
      throw MediaFailure("Thumbnail upload session does not belong to the active project.")
    }
    guard let session = thumbnailSessions.removeValue(forKey: uploadId) else {
      throw MediaFailure("Thumbnail upload session not found or expired.")
    }
    defer { try? fm.removeItem(at: session.stagingURL) }

    guard session.bytesWritten == session.expectedBytes else {
      throw MediaFailure("Thumbnail upload incomplete: expected \(session.expectedBytes) bytes, received \(session.bytesWritten).")
    }
    let stagingValues = try session.stagingURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
    guard stagingValues.isSymbolicLink != true,
          stagingValues.isRegularFile == true,
          Int64(stagingValues.fileSize ?? 0) == session.expectedBytes,
          session.stagingURL.resolvingSymlinksInPath().path.hasPrefix(session.resolvedUploadsPath + "/") else {
      throw MediaFailure("Thumbnail upload staging file verification failed.")
    }

    let data = try Data(contentsOf: session.stagingURL)
    return try await storage.saveProjectThumbnail(
      session.projectId,
      data: data,
      mimeType: session.mimeType
    )
  }

  func abortThumbnail(uploadId: String) async {
    pruneExpired()
    if let session = thumbnailSessions.removeValue(forKey: uploadId) {
      try? fm.removeItem(at: session.stagingURL)
    }
  }
}
