import Foundation

actor VisualUploadService {
  static let maxUploadBytes: Int64 = 50 * 1024 * 1024
  static let maxChunkBytes = 65_536
  static let maxConcurrentSessions = 4
  static let sessionTTL: TimeInterval = 15 * 60
  static let mimeToExt: [String: String] = [
    "video/mp4": "mp4",
    "video/quicktime": "mov",
    "video/x-m4v": "m4v",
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

  private let fm = FileManager.default
  private let storage: ProjectStorageService
  private var sessions: [String: Session] = [:]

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
  }

  func begin(projectId: String, mimeType: String, expectedBytes: Int64, label: String?) async throws -> String {
    pruneExpired()
    guard sessions.count < Self.maxConcurrentSessions else {
      throw MediaFailure("Too many concurrent visual uploads (maximum \(Self.maxConcurrentSessions)).")
    }
    guard let ext = Self.mimeToExt[mimeType] else {
      throw MediaFailure("Unsupported visual upload MIME type. Use video/mp4, video/quicktime, or video/x-m4v.")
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
  }
}
