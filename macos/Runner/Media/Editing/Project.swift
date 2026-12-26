import AVFoundation

extension Encodable {
  func jsonString() throws -> String {
    String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
  }
}

struct LayerStyle: Codable, Equatable {
  var x, y, width, height: Double
  var radius = 32.0
  var border = 0.0
  var borderColor = "FFFFFF"
  var matte = "0D1721"
  var padding = 0.0
  var fill = false
  var mirror = false
  var visible = true
  var locked = true
  var shape = "rounded"
  var opacity: Double?
  var crop: [Double]?

  var valid: Bool {
    [x, y, width, height, radius, border, padding].allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 16384 }
      && width >= 1 && height >= 1 && (0...1).contains(opacity ?? 1)
      && (crop.map { c in c.count == 4 && c.allSatisfy { (0...0.99).contains($0) }
         && c[0]+c[2] < 1 && c[1]+c[3] < 1 } ?? true)
  }
}

struct CanvasLayout: Codable, Equatable {
  var width = 1920.0
  var height = 1080.0
  var color = "0D1721"
  var gradient: String?
  var imageID: String?
  var screen = LayerStyle(x: 6, y: 8, width: 1632, height: 1064)
  var camera = LayerStyle(x: 1646, y: 810, width: 262, height: 262, fill: true)

  func size(shortSide: Int) -> CGSize {
    let factor = Double(shortSide) / min(width, height)
    func even(_ length: Double) -> Double { max(2, (length * factor / 2).rounded() * 2) }
    return CGSize(width: even(width), height: even(height))
  }

  func validate() throws {
    if let imageID, UUID(uuidString: imageID) == nil { throw MediaFailure("Invalid background reference.") }
    guard (64...8192).contains(width), (64...8192).contains(height),
          max(width, height) <= 3 * min(width, height), screen.valid, camera.valid else {
      throw MediaFailure("Invalid canvas or layer dimensions.")
    }
  }

  static func decode(_ json: String?) throws -> Self {
    guard let json else { return .init() }
    let value = try JSONDecoder().decode(Self.self, from: Data(json.utf8))
    try value.validate()
    return value
  }
}

struct EditMarker: Codable, Equatable { var id, label: String; var sourceMs: Int64 }

struct ProjectScript: Codable, Equatable {
  static let maxBytes = 200_000
  var text: String
  var updatedAt: Double
  var version: Int = 1

  func validate() throws {
    guard version >= 1, updatedAt.isFinite, text.utf8.count <= Self.maxBytes else {
      throw MediaFailure("Invalid or oversized script.")
    }
  }
}

struct VisualClip: Codable, Equatable {
  static let allowedExtensions = Set(["mp4", "mov", "m4v"])
  static let maxCount = 200
  static let maxPromptBytes = 8000
  static let maxTranscriptRefBytes = 512

  var id: String
  var label: String
  var relativeMediaPath: String
  var mediaDurationMs: Int64
  var sourceStartMs: Int64
  var sourceEndMs: Int64
  var timelineStartMs: Int64
  var timelineEndMs: Int64
  var muted: Bool = true
  var volume: Double = 0.0
  var fitMode: String = "fit"
  var origin: String = "imported"
  var prompt: String?
  var transcriptRef: String?

  func validate(projectDuration: Int64) throws {
    guard UUID(uuidString: id) != nil else {
      throw MediaFailure("Invalid visual clip identifier.")
    }
    guard label.utf8.count <= 500 else {
      throw MediaFailure("Visual clip label is too long.")
    }
    guard !relativeMediaPath.contains(".."), !relativeMediaPath.contains("\\") else {
      throw MediaFailure("Invalid visual clip path.")
    }
    let parts = relativeMediaPath.split(separator: "/", omittingEmptySubsequences: false)
    guard parts.count == 3, parts[0] == "Media", parts[1] == "Visuals" else {
      throw MediaFailure("Visual clip must live under Media/Visuals/.")
    }
    let filenameParts = String(parts[2]).split(separator: ".", omittingEmptySubsequences: false)
    guard filenameParts.count == 2,
          Self.allowedExtensions.contains(String(filenameParts[1]).lowercased()),
          String(filenameParts[0]).lowercased() == id.lowercased() else {
      throw MediaFailure("Invalid visual clip filename or extension.")
    }
    guard mediaDurationMs > 0 else {
      throw MediaFailure("Invalid visual clip duration.")
    }
    guard sourceStartMs >= 0, sourceEndMs > sourceStartMs, sourceEndMs <= mediaDurationMs else {
      throw MediaFailure("Invalid visual clip source range.")
    }
    guard timelineStartMs >= 0, timelineEndMs > timelineStartMs, timelineEndMs <= projectDuration else {
      throw MediaFailure("Invalid visual clip timeline range.")
    }
    guard (timelineEndMs - timelineStartMs) <= (sourceEndMs - sourceStartMs) else {
      throw MediaFailure("Visual clip timeline range exceeds its source range.")
    }
    if let prompt, prompt.utf8.count > Self.maxPromptBytes {
      throw MediaFailure("Visual clip prompt is too long.")
    }
    if let transcriptRef, transcriptRef.utf8.count > Self.maxTranscriptRefBytes {
      throw MediaFailure("Visual clip transcript reference is too long.")
    }
    guard volume.isFinite, (0...1).contains(volume) else {
      throw MediaFailure("Invalid visual clip volume.")
    }
    guard fitMode == "fit" || fitMode == "fill" else {
      throw MediaFailure("Invalid visual clip fit mode.")
    }
    guard origin == "ai_generated" || origin == "imported" else {
      throw MediaFailure("Invalid visual clip origin.")
    }
  }
}

struct EditState: Codable, Equatable {
  var layout = CanvasLayout()
  // Half-open source intervals in integer milliseconds.
  var ranges: [[Int64]] = []
  var volume = 1.0
  var muted = false
  var markers: [EditMarker]?
  var visualClips: [VisualClip]?

  func validate(_ duration: Int64) throws {
    try layout.validate()
    guard (0...1).contains(volume), !ranges.isEmpty else { throw MediaFailure("Invalid volume or empty timeline.") }
    var end: Int64 = 0
    for pair in ranges {
      guard pair.count == 2, pair[0] >= end, pair[0] < pair[1], pair[1] <= duration else {
        throw MediaFailure("Invalid or overlapping source ranges.")
      }
      end = pair[1]
    }
    if let visualClips, !visualClips.isEmpty {
      guard visualClips.count <= VisualClip.maxCount else {
        throw MediaFailure("Too many visual clips (maximum \(VisualClip.maxCount)).")
      }
      var seen = Set<String>()
      for clip in visualClips {
        try clip.validate(projectDuration: duration)
        guard seen.insert(clip.id.lowercased()).inserted else {
          throw MediaFailure("Duplicate visual clip identifier.")
        }
      }
      let sorted = visualClips.sorted { $0.timelineStartMs < $1.timelineStartMs }
      var previousEnd: Int64 = 0
      for clip in sorted {
        guard clip.timelineStartMs >= previousEnd else {
          throw MediaFailure("Overlapping visual clips are not allowed.")
        }
        previousEnd = clip.timelineEndMs
      }
    }
  }

  var duration: Int64 { ranges.reduce(0) { $0 + ($1[1] - $1[0]) } }
}

struct MovieProject: Codable {
  var version = 1
  var id = UUID().uuidString
  var name: String
  var created = Date().timeIntervalSince1970
  var modified = Date().timeIntervalSince1970
  var duration: Int64 = 0
  var editedDuration: Int64 = 0
  var media = "Media/sources.mov"
  var flattened = false
  var status = "recording"
  var width = 0
  var height = 0
  var fps = 30.0
  var audioRate = 0.0
  var channels = 0
  var firstSampleOffsets: [String: Double]?
  var trackOffsets: [String: Double] = [:]
  var trackIDs: [String: Int32] = [:]
  var initialLayout: CanvasLayout?
  var edit = EditState()
  var lastExport: String?
  var exportedAt: Double?
  var legacy: String?
  var thumbnail = "thumbnail.jpg"
  var recordingMode: String?
  var script: ProjectScript?

  var isCameraOnly: Bool { recordingMode == "camera_only" }

  static func decode(_ data: Data) throws -> Self {
    let header = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    guard let version = header?["version"] as? Int, version == 1 || version == 0 else {
      throw MediaFailure("Unsupported project schema. Update FrameCast before opening this project.")
    }
    var json = header!
    if version == 0 {
      json["version"] = 1
      json["thumbnail"] = "thumbnail.jpg"
      json["editedDuration"] = json["duration"]
    }
    var project = try JSONDecoder().decode(Self.self, from: JSONSerialization.data(withJSONObject: json))
    guard UUID(uuidString: project.id) != nil, project.media.hasPrefix("Media/"),
          project.media.split(separator: "/").count == 2, !project.media.contains(".."),
          project.thumbnail == "thumbnail.jpg", project.duration >= 0,
          project.recordingMode == nil || project.recordingMode == "screen_camera" || project.recordingMode == "camera_only" else {
      throw MediaFailure("Invalid project metadata.")
    }
    try project.script?.validate()
    if project.status == "ready" {
      try project.edit.validate(project.duration)
      project.editedDuration = project.edit.duration
    }
    return project
  }

  mutating func inspect(_ url: URL) async throws {
    let asset = AVURLAsset(url: url)
    let video = try await asset.loadTracks(withMediaType: .video)
    let audio = try await asset.loadTracks(withMediaType: .audio)
    let length = try await asset.load(.duration)
    guard length.isNumeric, length.seconds >= 0.04, length.seconds < 1e8,
          try await asset.load(.isPlayable), let first = video.first,
          flattened || (isCameraOnly ? !audio.isEmpty : (video.count >= 2 && !audio.isEmpty)) else {
      throw MediaFailure("Movie is incomplete or unreadable. Reveal its folder to inspect the original files.")
    }
    let dimensions = try await first.load(.naturalSize).applying(first.load(.preferredTransform))
    width = Int(abs(dimensions.width))
    height = Int(abs(dimensions.height))
    fps = Double(try await first.load(.nominalFrameRate))
    duration = Int64((length.seconds * 1000).rounded(.down))
    if edit.ranges.isEmpty { edit.ranges = [[0, duration]] }
    try edit.validate(duration)
    editedDuration = edit.duration
    if flattened {
      edit.layout.width = Double(max(64, width))
      edit.layout.height = Double(max(64, height))
      edit.layout.screen = LayerStyle(x: 0, y: 0, width: edit.layout.width, height: edit.layout.height, radius: 0)
      edit.layout.camera.visible = false
    }
    let tracks: [(String, AVAssetTrack?)]
    if flattened {
      tracks = [("screen", first), ("audio", audio.first)]
    } else if isCameraOnly {
      tracks = [("camera", first), ("audio", audio.first)]
    } else {
      tracks = [("screen", first), ("camera", video.last), ("audio", audio.first)]
    }
    for (key, track) in tracks {
      guard let track else { continue }
      trackIDs[key] = track.trackID
      trackOffsets[key] = try await track.load(.timeRange).start.seconds
    }
    if let track = audio.first, let format = try await track.load(.formatDescriptions).first,
       let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee {
      audioRate = asbd.mSampleRate
      channels = Int(asbd.mChannelsPerFrame)
    }
    status = "ready"
  }
}
