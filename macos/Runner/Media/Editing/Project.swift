import AVFoundation

extension Encodable {
  func jsonString() throws -> String {
    String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
  }
}

enum SchemaV2 {
  static let imageExtensions = Set(["png", "jpg", "jpeg", "webp"])
  static let videoExtensions = Set(["mp4", "mov", "m4v"])
  static let audioExtensions = Set(["m4a", "mp3", "wav", "aif", "aiff", "caf"])
  static let allowedExtensions = videoExtensions.union(imageExtensions).union(audioExtensions)
  static let validAssetKinds = Set([
    "screen_camera",
    "screen_only",
    "camera_only",
    "ai_video",
    "ai_placeholder",
    "imported_video",
    "image",
    "audio",
    "flattened_legacy",
    "script",
  ])
  static let validAssetOrigins = Set([
    "recorded",
    "ai_generated",
    "imported",
    "placeholder",
  ])
  static let validAssetTrackRoles = Set(["screen", "camera", "audio", "video"])
  static let sourceRoles = Set(["screen", "camera", "audio", "video"])
  static let trackKinds = Set(["video", "audio"])
  static let maxTracks = 50
  static let trackHeights = 32.0...160.0
  static let validFitModes = Set(["fit", "fill"])

  static let maxAssets = 200
  static let maxClips = 500
  static let maxLabelBytes = 500
  static let maxPromptBytes = 8000
  static let maxRefBytes = 512
  static let maxAssetFolders = 100
  static let maxFolderNameBytes = 128
  static let maxDescriptionChars = 5000
  static let maxDescriptionBytes = 10000
  static let maxTagCount = 50
  static let maxTagBytes = 100
  static let maxTotalTagsChars = 500

  /// Exact cross-language deterministic UUID matching Dart's `deterministicUuid(seed)`.
  static func deterministicUuid(_ seed: String) -> String {
    func fnv1a32(_ input: String) -> UInt32 {
      var hash: UInt32 = 0x811c9dc5
      for byte in input.utf8 {
        hash ^= UInt32(byte)
        hash = hash &* 0x01000193
      }
      return hash
    }

    let lanes = [
      fnv1a32(seed),
      fnv1a32("1:\(seed)"),
      fnv1a32("2:\(seed)"),
      fnv1a32("3:\(seed)"),
    ]
    var bytes: [UInt8] = []
    bytes.reserveCapacity(16)
    for lane in lanes {
      bytes.append(UInt8((lane >> 24) & 0xFF))
      bytes.append(UInt8((lane >> 16) & 0xFF))
      bytes.append(UInt8((lane >> 8) & 0xFF))
      bytes.append(UInt8(lane & 0xFF))
    }
    bytes[6] = (bytes[6] & 0x0F) | 0x50
    bytes[8] = (bytes[8] & 0x3F) | 0x80

    func hex(_ slice: ArraySlice<UInt8>) -> String {
      slice.map { String(format: "%02x", $0) }.joined()
    }
    return "\(hex(bytes[0..<4]))-\(hex(bytes[4..<6]))-\(hex(bytes[6..<8]))-\(hex(bytes[8..<10]))-\(hex(bytes[10..<16]))"
  }

  static func isValidRelativeMediaPath(_ path: String) -> Bool {
    guard !path.isEmpty,
          !path.hasPrefix("/"),
          !path.contains(".."),
          !path.contains("\\"),
          path.hasPrefix("Media/") else {
      return false
    }
    let parts = path.split(separator: "/", omittingEmptySubsequences: false)
    guard parts.count >= 2, parts[0] == "Media", parts.allSatisfy({ !$0.isEmpty }) else {
      return false
    }
    let filename = String(parts.last!)
    guard let dotIndex = filename.lastIndex(of: "."), dotIndex != filename.startIndex else {
      return false
    }
    let ext = filename[filename.index(after: dotIndex)...].lowercased()
    return allowedExtensions.contains(ext)
  }

  static func isAudioFile(_ path: String) -> Bool {
    audioExtensions.contains((path as NSString).pathExtension.lowercased())
  }

  /// Opens a media file. Sound files need exact timing: the length of an MP3 is otherwise a guess.
  static func mediaAsset(_ url: URL) -> AVURLAsset {
    AVURLAsset(url: url, options: isAudioFile(url.path) ? [AVURLAssetPreferPreciseDurationAndTimingKey: true] : nil)
  }

  static func isValidThumbnailRelativePath(_ path: String) -> Bool {
    guard !path.isEmpty,
          !path.hasPrefix("/"),
          !path.contains(".."),
          !path.contains("\\") else {
      return false
    }
    let parts = path.split(separator: "/", omittingEmptySubsequences: false)
    guard parts.count == 3, parts[0] == "Media", parts[1] == "Thumbnails" else {
      return false
    }
    let filename = String(parts[2])
    guard !filename.isEmpty,
          let dotIndex = filename.lastIndex(of: "."),
          dotIndex != filename.startIndex,
          dotIndex != filename.index(before: filename.endIndex) else {
      return false
    }
    let ext = filename[filename.index(after: dotIndex)...].lowercased()
    return imageExtensions.contains(ext)
  }

  static func normalizeTags(_ rawTags: [String]) -> [String] {
    var result: [String] = []
    var seen = Set<String>()
    var totalChars = 0
    for raw in rawTags {
      let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed.isEmpty { continue }
      if trimmed.utf8.count > maxTagBytes { continue }
      let key = trimmed.lowercased()
      if seen.contains(key) { continue }
      if result.count >= maxTagCount { break }
      if totalChars + trimmed.count > maxTotalTagsChars { break }
      seen.insert(key)
      result.append(trimmed)
      totalChars += trimmed.count
    }
    return result
  }

  static func isValidHexColor(_ value: String) -> Bool {
    let raw = value.hasPrefix("#") ? String(value.dropFirst()) : value
    guard raw.count == 6 || raw.count == 8 else { return false }
    return raw.unicodeScalars.allSatisfy { scalar in
      (0x30...0x39).contains(scalar.value)
        || (0x41...0x46).contains(scalar.value)
        || (0x61...0x66).contains(scalar.value)
    }
  }

  static func clampUTF8(_ value: String, maxBytes: Int) -> String {
    if value.utf8.count <= maxBytes { return value }
    var result = ""
    var count = 0
    for char in value {
      let bytes = String(char).utf8.count
      if count + bytes > maxBytes { break }
      result.append(char)
      count += bytes
    }
    return result.isEmpty ? "Recording" : result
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

extension LayerStyle {
  /// Older projects and hand-written edits may leave fields out.
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 0
    y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 0
    width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 1
    height = try c.decodeIfPresent(Double.self, forKey: .height) ?? 1
    radius = try c.decodeIfPresent(Double.self, forKey: .radius) ?? 32
    border = try c.decodeIfPresent(Double.self, forKey: .border) ?? 0
    borderColor = try c.decodeIfPresent(String.self, forKey: .borderColor) ?? "FFFFFF"
    matte = try c.decodeIfPresent(String.self, forKey: .matte) ?? "0D1721"
    padding = try c.decodeIfPresent(Double.self, forKey: .padding) ?? 0
    fill = try c.decodeIfPresent(Bool.self, forKey: .fill) ?? false
    mirror = try c.decodeIfPresent(Bool.self, forKey: .mirror) ?? false
    visible = try c.decodeIfPresent(Bool.self, forKey: .visible) ?? true
    locked = try c.decodeIfPresent(Bool.self, forKey: .locked) ?? true
    shape = try c.decodeIfPresent(String.self, forKey: .shape) ?? "rounded"
    opacity = try c.decodeIfPresent(Double.self, forKey: .opacity)
    crop = try c.decodeIfPresent([Double].self, forKey: .crop)
  }

  static func fullCanvas(_ layout: CanvasLayout, fill: Bool = false) -> LayerStyle {
    LayerStyle(x: 0, y: 0, width: layout.width, height: layout.height, radius: 0, fill: fill)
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

struct AssetTrackInfo: Codable, Equatable {
  var trackID: Int32
  var offsetSec: Double
}

struct AssetMetadata: Codable, Equatable {
  var prompt: String?
  var scriptBeatRef: String?
  var transcriptRef: String?
  var scriptText: String?
  var captureMode: String?
  var takeCameraId: String?
  var initialLayout: CanvasLayout?

  func validate() throws {
    if let prompt, prompt.utf8.count > SchemaV2.maxPromptBytes {
      throw MediaFailure("Asset prompt exceeds maximum length (\(SchemaV2.maxPromptBytes) bytes).")
    }
    if let scriptBeatRef, scriptBeatRef.utf8.count > SchemaV2.maxRefBytes {
      throw MediaFailure("Asset scriptBeatRef exceeds maximum length (\(SchemaV2.maxRefBytes) bytes).")
    }
    if let transcriptRef, transcriptRef.utf8.count > SchemaV2.maxRefBytes {
      throw MediaFailure("Asset transcriptRef exceeds maximum length (\(SchemaV2.maxRefBytes) bytes).")
    }
    if let scriptText, scriptText.utf8.count > ProjectScript.maxBytes {
      throw MediaFailure("Asset scriptText exceeds maximum length (\(ProjectScript.maxBytes) bytes).")
    }
    if let captureMode, !["screen_camera", "screen_only", "camera_only"].contains(captureMode) {
      throw MediaFailure("Invalid asset captureMode.")
    }
    try initialLayout?.validate()
  }
}

struct AssetFolder: Codable, Equatable {
  var id: String
  var name: String
  var parentId: String?
  var createdAt: Double

  func validate() throws {
    guard UUID(uuidString: id) != nil else {
      throw MediaFailure("Invalid asset folder identifier.")
    }
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.utf8.count <= SchemaV2.maxFolderNameBytes else {
      throw MediaFailure("Asset folder name must be non-empty and at most \(SchemaV2.maxFolderNameBytes) UTF-8 bytes.")
    }
    if let parentId, UUID(uuidString: parentId) == nil {
      throw MediaFailure("Invalid asset folder parentId.")
    }
    guard createdAt.isFinite else {
      throw MediaFailure("Asset folder createdAt must be finite.")
    }
  }
}

struct ProjectAsset: Codable, Equatable {
  var id: String
  var kind: String
  var label: String
  var relativeMediaPath: String?
  var mediaDurationMs: Int64
  var width: Int
  var height: Int
  var fps: Double
  var audioRate: Double
  var channels: Int
  var tracks: [String: AssetTrackInfo]
  var createdAt: Double
  var origin: String
  var metadata: AssetMetadata?
  var folderId: String?

  func validate() throws {
    guard UUID(uuidString: id) != nil else {
      throw MediaFailure("Invalid asset identifier.")
    }
    if let folderId, UUID(uuidString: folderId) == nil {
      throw MediaFailure("Invalid asset folderId.")
    }
    guard SchemaV2.validAssetKinds.contains(kind) else {
      throw MediaFailure("Invalid asset kind: \(kind).")
    }
    guard SchemaV2.validAssetOrigins.contains(origin) else {
      throw MediaFailure("Invalid asset origin: \(origin).")
    }
    guard !label.isEmpty, label.utf8.count <= SchemaV2.maxLabelBytes else {
      throw MediaFailure("Asset label must be non-empty and at most \(SchemaV2.maxLabelBytes) UTF-8 bytes.")
    }
    if kind == "ai_placeholder" || kind == "script" {
      guard relativeMediaPath == nil else {
        let kindLabel = kind == "script" ? "Script" : "Placeholder"
        throw MediaFailure("\(kindLabel) asset must not have a relativeMediaPath.")
      }
    } else {
      guard let path = relativeMediaPath, SchemaV2.isValidRelativeMediaPath(path) else {
        throw MediaFailure("Invalid or missing asset relativeMediaPath.")
      }
      guard (kind == "audio") == SchemaV2.isAudioFile(path) else {
        throw MediaFailure("The asset kind does not match its file type.")
      }
    }
    if kind == "audio" {
      guard width == 0, height == 0, Set(tracks.keys) == ["audio"],
            origin == "imported" || origin == "ai_generated" else {
        throw MediaFailure("Invalid audio asset.")
      }
    }
    guard mediaDurationMs > 0 else {
      throw MediaFailure("Asset mediaDurationMs must be positive.")
    }
    guard width >= 0, height >= 0, channels >= 0 else {
      throw MediaFailure("Asset dimensions and channels must be non-negative.")
    }
    guard fps.isFinite, fps >= 0 else {
      throw MediaFailure("Asset fps must be finite and non-negative.")
    }
    guard audioRate.isFinite, audioRate >= 0 else {
      throw MediaFailure("Asset audioRate must be finite and non-negative.")
    }
    guard createdAt.isFinite else {
      throw MediaFailure("Asset createdAt must be finite.")
    }
    for (role, info) in tracks {
      guard SchemaV2.validAssetTrackRoles.contains(role) else {
        throw MediaFailure("Invalid asset track role: \(role).")
      }
      guard info.offsetSec.isFinite else {
        throw MediaFailure("Asset track offsetSec must be finite.")
      }
    }
    try metadata?.validate()
  }
}

struct TimelineClip: Codable, Equatable {
  var id: String
  var assetId: String
  var trackId: String
  /// Which stream of the asset is read. Moving the clip never changes it.
  var sourceRole: String
  var sourceStartMs: Int64
  var sourceEndMs: Int64
  var timelineStartMs: Int64
  var timelineEndMs: Int64
  var label: String?
  var groupId: String?
  var muted: Bool
  var volume: Double
  var fitMode: String
  var layerOverride: LayerStyle?
  var placeholder: Bool

  var isAudio: Bool { sourceRole == "audio" }

  func validate(asset: ProjectAsset) throws {
    guard UUID(uuidString: id) != nil else {
      throw MediaFailure("Invalid clip identifier.")
    }
    guard SchemaV2.sourceRoles.contains(sourceRole) else {
      throw MediaFailure("Invalid clip sourceRole: \(sourceRole).")
    }
    guard sourceStartMs >= 0, sourceEndMs > sourceStartMs, sourceEndMs <= asset.mediaDurationMs else {
      throw MediaFailure("Invalid clip source range.")
    }
    guard timelineStartMs >= 0, timelineEndMs > timelineStartMs else {
      throw MediaFailure("Invalid clip timeline range.")
    }
    guard (timelineEndMs - timelineStartMs) <= (sourceEndMs - sourceStartMs) else {
      throw MediaFailure("Clip timeline duration exceeds its source duration.")
    }
    if let label, label.utf8.count > SchemaV2.maxLabelBytes {
      throw MediaFailure("Clip label exceeds maximum length (\(SchemaV2.maxLabelBytes) bytes).")
    }
    if let groupId, UUID(uuidString: groupId) == nil {
      throw MediaFailure("Invalid clip groupId.")
    }
    guard volume.isFinite, (0...1).contains(volume) else {
      throw MediaFailure("Clip volume must be finite and between 0 and 1.")
    }
    guard SchemaV2.validFitModes.contains(fitMode) else {
      throw MediaFailure("Invalid clip fitMode: \(fitMode).")
    }
    if let layerOverride, !layerOverride.valid {
      throw MediaFailure("Invalid clip layerOverride.")
    }
  }
}

/// One row of the timeline. Tracks are listed top to bottom and the first video
/// track is the front of the picture. Position is the only stacking order.
struct TimelineTrack: Codable, Equatable {
  var id: String
  var kind: String
  var name: String
  var suggestedRole: String?
  var color: String?
  var locked = false
  var hidden = false
  var muted = false
  var solo = false
  var syncLock = true
  var height = 56.0
  var frame: LayerStyle?

  func validate() throws {
    guard UUID(uuidString: id) != nil else {
      throw MediaFailure("Invalid track id: \(id)")
    }
    guard SchemaV2.trackKinds.contains(kind) else {
      throw MediaFailure("Invalid track kind: \(kind)")
    }
    guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          name.utf8.count <= SchemaV2.maxLabelBytes else {
      throw MediaFailure("Track name must be non-empty and at most \(SchemaV2.maxLabelBytes) UTF-8 bytes.")
    }
    if let suggestedRole, !SchemaV2.sourceRoles.contains(suggestedRole) {
      throw MediaFailure("Invalid track suggestedRole: \(suggestedRole)")
    }
    if let color, !SchemaV2.isValidHexColor(color) {
      throw MediaFailure("Invalid track color hex: \(color)")
    }
    guard SchemaV2.trackHeights.contains(height) else {
      throw MediaFailure("Track height must be between 32 and 160.")
    }
    if let frame, kind != "video" || !frame.valid {
      throw MediaFailure("Invalid track frame for \"\(name)\".")
    }
  }
}

extension TimelineTrack {
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    kind = try c.decode(String.self, forKey: .kind)
    name = try c.decode(String.self, forKey: .name)
    suggestedRole = try c.decodeIfPresent(String.self, forKey: .suggestedRole)
    color = try c.decodeIfPresent(String.self, forKey: .color)
    locked = try c.decodeIfPresent(Bool.self, forKey: .locked) ?? false
    hidden = try c.decodeIfPresent(Bool.self, forKey: .hidden) ?? false
    muted = try c.decodeIfPresent(Bool.self, forKey: .muted) ?? false
    solo = try c.decodeIfPresent(Bool.self, forKey: .solo) ?? false
    syncLock = try c.decodeIfPresent(Bool.self, forKey: .syncLock) ?? true
    height = try c.decodeIfPresent(Double.self, forKey: .height) ?? 56
    frame = try c.decodeIfPresent(LayerStyle.self, forKey: .frame)
  }
}

/// The rules in `lib/features/editor/domain/track_model.dart`. The web engine follows
/// them too; `test/fixtures/track_*.json` keeps all three in agreement.
enum TrackRules {
  /// Checks the tracks and that every clip sits on a track of its own kind.
  static func validate(_ tracks: [TimelineTrack], _ clips: [TimelineClip]) throws {
    guard tracks.count <= SchemaV2.maxTracks else {
      throw MediaFailure("Too many tracks (maximum \(SchemaV2.maxTracks)).")
    }
    var trackByID: [String: TimelineTrack] = [:]
    var seenAudio = false
    for track in tracks {
      try track.validate()
      guard trackByID.updateValue(track, forKey: track.id.lowercased()) == nil else {
        throw MediaFailure("Duplicate track id: \(track.id)")
      }
      if track.kind == "audio" {
        seenAudio = true
      } else if seenAudio {
        throw MediaFailure("Video tracks must be above audio tracks.")
      }
    }
    for clip in clips {
      guard let track = trackByID[clip.trackId.lowercased()] else {
        throw MediaFailure("Clip \"\(clip.id)\" references missing track \"\(clip.trackId)\".")
      }
      guard SchemaV2.sourceRoles.contains(clip.sourceRole) else {
        throw MediaFailure("Invalid clip sourceRole: \(clip.sourceRole)")
      }
      guard clip.isAudio == (track.kind == "audio") else {
        throw MediaFailure("Clip \"\(clip.id)\" does not match track kind \"\(track.kind)\".")
      }
    }
  }

  /// A clip's own frame, else its track's. Nil means the full canvas. Inherited
  /// frames take their fill from the clip.
  static func frame(of clip: TimelineClip, on track: TimelineTrack?) -> LayerStyle? {
    if let own = clip.layerOverride { return own }
    var inherited = track?.frame
    inherited?.fill = clip.fitMode == "fill"
    return inherited
  }

  /// Clips that can appear in the picture at some time, back to front.
  static func pictureClips(_ tracks: [TimelineTrack], _ clips: [TimelineClip]) -> [TimelineClip] {
    let video = tracks.filter { $0.kind == "video" }
    let solo = video.contains(where: \.solo)
    let clipsByTrack = Dictionary(grouping: clips) { $0.trackId.lowercased() }
    var result: [TimelineClip] = []
    for track in video.reversed() where !track.hidden && (!solo || track.solo) {
      for clip in clipsByTrack[track.id.lowercased()] ?? []
      where (clip.layerOverride ?? track.frame)?.visible != false {
        result.append(clip)
      }
    }
    return result
  }

  /// Clips that make the picture at `ms`, back to front.
  static func pictureClips(_ tracks: [TimelineTrack], _ clips: [TimelineClip], at ms: Int64) -> [TimelineClip] {
    pictureClips(tracks, clips).filter { ms >= $0.timelineStartMs && ms < $0.timelineEndMs }
  }

  /// Clips allowed to make sound. Hiding a track does not silence it. While an
  /// audio track is soloed, only soloed tracks of either kind are heard.
  static func audibleClips(_ tracks: [TimelineTrack], _ clips: [TimelineClip]) -> [TimelineClip] {
    let solo = tracks.contains { $0.kind == "audio" && $0.solo }
    let heard = Set(tracks.filter { !$0.muted && (!solo || $0.solo) }.map { $0.id.lowercased() })
    return clips.filter { !$0.muted && $0.volume > 0 && heard.contains($0.trackId.lowercased()) }
  }
}

/// A clip as schema v2 stored it: a fixed lane name and a stacking number.
private struct ClipV2: Decodable {
  var id: String
  var assetId: String
  var track: String
  var sourceStartMs: Int64
  var sourceEndMs: Int64
  var timelineStartMs: Int64
  var timelineEndMs: Int64
  var label: String?
  var groupId: String?
  var muted: Bool
  var volume: Double
  var fitMode: String
  var layerOverride: LayerStyle?
  var zIndex: Int
  var placeholder: Bool

  func overlaps(_ other: ClipV2) -> Bool {
    timelineStartMs < other.timelineEndMs && other.timelineStartMs < timelineEndMs
  }
}

/// Builds v3 tracks from v2 clips without changing the picture.
private struct TrackMigration {
  /// Back to front, the order v2 used to break `zIndex` ties.
  static let lanes = ["main", "screen", "camera", "overlay"]
  static let names = [
    "main": "Main", "screen": "Screen", "camera": "Camera", "overlay": "Overlay", "audio": "Audio",
  ]

  let projectId: String
  let layout: CanvasLayout
  let old: [ClipV2]
  private var tracks: [TimelineTrack] = []
  private var clips: [TimelineClip]
  private var laneCounts: [String: Int] = [:]

  /// Positions in `old` that share a new track.
  private typealias Layer = (lane: String, members: [Int])

  static func migrate(_ old: [ClipV2], projectId: String, layout: CanvasLayout) throws
    -> (tracks: [TimelineTrack], clips: [TimelineClip]) {
    if let bad = old.first(where: { names[$0.track] == nil }) {
      throw MediaFailure("Invalid clip track: \(bad.track).")
    }
    var migration = TrackMigration(old, projectId: projectId, layout: layout)
    migration.run()
    return (migration.tracks, migration.clips)
  }

  private init(_ old: [ClipV2], projectId: String, layout: CanvasLayout) {
    self.old = old
    self.projectId = projectId
    self.layout = layout
    clips = old.map { clip in
      TimelineClip(
        id: clip.id,
        assetId: clip.assetId,
        trackId: "",
        sourceRole: Self.role(of: clip.track),
        sourceStartMs: clip.sourceStartMs,
        sourceEndMs: clip.sourceEndMs,
        timelineStartMs: clip.timelineStartMs,
        timelineEndMs: clip.timelineEndMs,
        label: clip.label,
        groupId: clip.groupId,
        muted: clip.muted,
        volume: clip.volume,
        fitMode: clip.fitMode,
        layerOverride: clip.layerOverride,
        placeholder: clip.placeholder
      )
    }
  }

  private static func role(of lane: String) -> String {
    lane == "main" || lane == "overlay" ? "video" : lane
  }

  private mutating func run() {
    let visual = old.indices.filter { old[$0].track != "audio" }.sorted { isBehind(old[$0], old[$1]) }
    let layers = wholeLanes(visual) ?? splitLanes(visual)
    for layer in layers.reversed() { addTrack(layer) }
    let audio = old.indices.filter { old[$0].track == "audio" }
    if !audio.isEmpty { addTrack(("audio", audio)) }
  }

  private func isBehind(_ a: ClipV2, _ b: ClipV2) -> Bool {
    if a.zIndex != b.zIndex { return a.zIndex < b.zIndex }
    if a.track != b.track {
      return Self.lanes.firstIndex(of: a.track)! < Self.lanes.firstIndex(of: b.track)!
    }
    return a.id < b.id
  }

  /// One layer per lane, back to front, or nil when no order of whole lanes
  /// keeps the picture. Order matters only where clips overlap.
  private func wholeLanes(_ visual: [Int]) -> [Layer]? {
    var left = Self.lanes.filter { lane in visual.contains { old[$0].track == lane } }
    var above: [String: Set<String>] = [:]
    for (position, i) in visual.enumerated() {
      for j in visual.dropFirst(position + 1)
      where old[i].track != old[j].track && old[i].overlaps(old[j]) {
        above[old[i].track, default: []].insert(old[j].track)
      }
    }
    var result: [Layer] = []
    while !left.isEmpty {
      guard let next = left.firstIndex(where: { lane in
        !left.contains { above[$0, default: []].contains(lane) }
      }) else { return nil }
      let lane = left.remove(at: next)
      result.append((lane, visual.filter { old[$0].track == lane }))
    }
    return result
  }

  /// Splits a lane wherever another lane passes through it.
  private func splitLanes(_ visual: [Int]) -> [Layer] {
    var stack: [Layer] = []
    for i in visual {
      let covered = stack.lastIndex { layer in layer.members.contains { old[$0].overlaps(old[i]) } }
      let from = covered.map { $0 + 1 } ?? 0
      if let at = stack.indices.first(where: { $0 >= from && stack[$0].lane == old[i].track }) {
        stack[at].members.append(i)
      } else {
        stack.append((old[i].track, [i]))
      }
    }
    return stack
  }

  private mutating func addTrack(_ layer: Layer) {
    let lane = layer.lane
    let number = laneCounts[lane, default: 0] + 1
    laneCounts[lane] = number
    let id = SchemaV2.deterministicUuid("\(projectId):track:\(lane):\(number)")
    let name = Self.names[lane]!
    let frame = lane == "audio" ? nil : liftFrame(layer)
    for i in layer.members { clips[i].trackId = id }
    tracks.append(TimelineTrack(
      id: id,
      kind: lane == "audio" ? "audio" : "video",
      name: number == 1 ? name : "\(name) \(number)",
      suggestedRole: Self.role(of: lane),
      frame: frame
    ))
  }

  /// The frame v2 gave a clip without its own, or nil for the full canvas.
  private func laneFrame(_ lane: String) -> LayerStyle? {
    var frame: LayerStyle?
    switch lane {
    case "screen": frame = layout.screen
    case "camera": frame = layout.camera
    case "overlay": frame = layout.screen.visible ? layout.screen : nil
    default: frame = nil
    }
    frame?.visible = true
    return frame
  }

  /// Gives the track the frame most of its clips use, so that a preset can move
  /// them together. Clips that differ keep their own; the picture is unchanged.
  private mutating func liftFrame(_ layer: Layer) -> LayerStyle? {
    let inherited = laneFrame(layer.lane)
    let ordered = layer.members.sorted {
      if old[$0].timelineStartMs != old[$1].timelineStartMs {
        return old[$0].timelineStartMs < old[$1].timelineStartMs
      }
      return old[$0].id < old[$1].id
    }
    var frames: [LayerStyle?] = []
    var uses: [Int] = []
    var choices: [Int?] = []  // For each ordered clip, its position in `frames`.
    for i in ordered {
      let own = old[i].layerOverride
      // Only a frame that inheriting would reproduce exactly can be lifted.
      if let own, !own.visible || own.fill != (old[i].fitMode == "fill") {
        choices.append(nil)
        continue
      }
      // An inherited fill comes from the clip, so it must not tell frames apart.
      var frame = own ?? inherited
      frame?.fill = false
      if let known = frames.firstIndex(of: frame) {
        uses[known] += 1
        choices.append(known)
      } else {
        frames.append(frame)
        uses.append(1)
        choices.append(frames.count - 1)
      }
    }
    guard let most = uses.max(), let winner = uses.firstIndex(of: most) else { return inherited }
    for (i, choice) in zip(ordered, choices) {
      if choice == winner {
        clips[i].layerOverride = nil
      } else if clips[i].layerOverride == nil {
        var own = inherited ?? .fullCanvas(layout)
        own.fill = old[i].fitMode == "fill"
        clips[i].layerOverride = own
      }
    }
    // Rendering ignores this fill; clips added to the track start with it.
    var lifted = frames[winner]
    let first = ordered[choices.firstIndex(of: winner)!]
    lifted?.fill = old[first].fitMode == "fill"
    return lifted
  }
}

struct ClipGroup: Codable, Equatable {
  var id: String
  var name: String
  var clipIds: [String]
  var color: String?
  var createdAt: Double

  func validate() throws {
    guard UUID(uuidString: id) != nil else {
      throw MediaFailure("Invalid group identifier.")
    }
    guard !name.isEmpty, name.utf8.count <= SchemaV2.maxLabelBytes else {
      throw MediaFailure("Group name must be non-empty and at most \(SchemaV2.maxLabelBytes) UTF-8 bytes.")
    }
    guard !clipIds.isEmpty else {
      throw MediaFailure("Group must contain at least one clip.")
    }
    guard createdAt.isFinite else {
      throw MediaFailure("Group createdAt must be finite.")
    }
    if let color, !SchemaV2.isValidHexColor(color) {
      throw MediaFailure("Invalid group color hex.")
    }
    var seen = Set<String>()
    for clipId in clipIds {
      guard UUID(uuidString: clipId) != nil else {
        throw MediaFailure("Invalid clip identifier in group.")
      }
      guard seen.insert(clipId.lowercased()).inserted else {
        throw MediaFailure("Duplicate clip identifier in group.")
      }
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

  func validate(_ duration: Int64, allowEmptyRanges: Bool = false) throws {
    try layout.validate()
    guard volume.isFinite, (0...1).contains(volume) else {
      throw MediaFailure("Invalid volume.")
    }
    guard allowEmptyRanges || !ranges.isEmpty else {
      throw MediaFailure("Invalid volume or empty timeline.")
    }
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

/// Decodes an `editJson` payload from Flutter `EditHistory` that carries `EditState`
/// fields alongside optional top-level `assets`, `clips`, `tracks`, and `groups`.
struct EditPayload {
  let edit: EditState
  let assets: [ProjectAsset]?
  let clips: [TimelineClip]?
  let tracks: [TimelineTrack]?
  let groups: [ClipGroup]?
  let assetFolders: [AssetFolder]?

  static func decode(_ json: String) throws -> Self {
    let data = Data(json.utf8)
    let edit = try JSONDecoder().decode(EditState.self, from: data)
    let raw = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    let decoder = JSONDecoder()

    var assets: [ProjectAsset]?
    if let rawAssets = raw?["assets"] {
      let assetData = try JSONSerialization.data(withJSONObject: rawAssets)
      assets = try decoder.decode([ProjectAsset].self, from: assetData)
    }

    var clips: [TimelineClip]?
    if let rawClips = raw?["clips"] {
      let clipData = try JSONSerialization.data(withJSONObject: rawClips)
      clips = try decoder.decode([TimelineClip].self, from: clipData)
    }

    var tracks: [TimelineTrack]?
    if let rawTracks = raw?["tracks"] {
      let trackData = try JSONSerialization.data(withJSONObject: rawTracks)
      tracks = try decoder.decode([TimelineTrack].self, from: trackData)
    }

    var groups: [ClipGroup]?
    if let rawGroups = raw?["groups"] {
      let groupData = try JSONSerialization.data(withJSONObject: rawGroups)
      groups = try decoder.decode([ClipGroup].self, from: groupData)
    }

    var assetFolders: [AssetFolder]?
    if let rawFolders = raw?["assetFolders"] {
      let folderData = try JSONSerialization.data(withJSONObject: rawFolders)
      assetFolders = try decoder.decode([AssetFolder].self, from: folderData)
    }

    return Self(edit: edit, assets: assets, clips: clips, tracks: tracks, groups: groups, assetFolders: assetFolders)
  }
}

struct MovieProject: Codable {
  static let currentVersion = 3
  var version = MovieProject.currentVersion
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
  var assets: [ProjectAsset] = []
  var clips: [TimelineClip] = []
  var tracks: [TimelineTrack] = []
  var groups: [ClipGroup] = []
  var assetFolders: [AssetFolder] = []
  var description: String = ""
  var tags: [String] = []
  var customThumbnailPath: String? = nil
  /// Texts written for one platform only.
  var publishTexts: PublishTexts?
  /// The primary recording has been turned into assets and clips, so an empty
  /// clip list means the user emptied the timeline. Web projects use the same key.
  var sourcesAdopted = false

  var isCameraOnly: Bool { recordingMode == "camera_only" }
  var isScreenOnly: Bool { recordingMode == "screen_only" }
  var isEmptyV2Project: Bool { version >= 2 && media.isEmpty && assets.isEmpty && clips.isEmpty }
  var computedTimelineDurationMs: Int64 { clips.map(\.timelineEndMs).max() ?? 0 }
  var isEmptiedTimeline: Bool { sourcesAdopted && clips.isEmpty }
  var allowsEmptyRanges: Bool { version >= 2 && (media.isEmpty || !clips.isEmpty || sourcesAdopted) }
  /// Length of the edited movie, or 0 when no clip is left to play.
  var editedLengthMs: Int64 {
    if !clips.isEmpty { return computedTimelineDurationMs }
    return media.isEmpty || isEmptiedTimeline ? 0 : edit.duration
  }

  enum CodingKeys: String, CodingKey {
    case version, id, name, created, modified, duration, editedDuration, media, flattened, status
    case width, height, fps, audioRate, channels, firstSampleOffsets, trackOffsets, trackIDs
    case initialLayout, edit, lastExport, exportedAt, legacy, thumbnail, recordingMode, script
    case assets, clips, tracks, groups, assetFolders, description, tags, customThumbnailPath, sourcesAdopted
    case publishTexts
  }

  init(
    version: Int = MovieProject.currentVersion,
    id: String = UUID().uuidString,
    name: String,
    created: Double = Date().timeIntervalSince1970,
    modified: Double = Date().timeIntervalSince1970,
    duration: Int64 = 0,
    editedDuration: Int64 = 0,
    media: String = "Media/sources.mov",
    flattened: Bool = false,
    status: String = "recording",
    width: Int = 0,
    height: Int = 0,
    fps: Double = 30.0,
    audioRate: Double = 0.0,
    channels: Int = 0,
    firstSampleOffsets: [String: Double]? = nil,
    trackOffsets: [String: Double] = [:],
    trackIDs: [String: Int32] = [:],
    initialLayout: CanvasLayout? = nil,
    edit: EditState = EditState(),
    lastExport: String? = nil,
    exportedAt: Double? = nil,
    legacy: String? = nil,
    thumbnail: String = "thumbnail.jpg",
    recordingMode: String? = nil,
    script: ProjectScript? = nil,
    assets: [ProjectAsset] = [],
    clips: [TimelineClip] = [],
    tracks: [TimelineTrack] = [],
    groups: [ClipGroup] = [],
    assetFolders: [AssetFolder] = [],
    description: String = "",
    tags: [String] = [],
    customThumbnailPath: String? = nil
  ) {
    self.version = version
    self.id = id
    self.name = name
    self.created = created
    self.modified = modified
    self.duration = duration
    self.editedDuration = editedDuration
    self.media = media
    self.flattened = flattened
    self.status = status
    self.width = width
    self.height = height
    self.fps = fps
    self.audioRate = audioRate
    self.channels = channels
    self.firstSampleOffsets = firstSampleOffsets
    self.trackOffsets = trackOffsets
    self.trackIDs = trackIDs
    self.initialLayout = initialLayout
    self.edit = edit
    self.lastExport = lastExport
    self.exportedAt = exportedAt
    self.legacy = legacy
    self.thumbnail = thumbnail
    self.recordingMode = recordingMode
    self.script = script
    self.assets = assets
    self.clips = clips
    self.tracks = tracks
    self.groups = groups
    self.assetFolders = assetFolders
    self.description = description
    self.tags = tags
    self.customThumbnailPath = customThumbnailPath
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    version = try c.decodeIfPresent(Int.self, forKey: .version) ?? MovieProject.currentVersion
    id = try c.decode(String.self, forKey: .id)
    name = try c.decode(String.self, forKey: .name)
    created = try c.decode(Double.self, forKey: .created)
    modified = try c.decode(Double.self, forKey: .modified)
    duration = try c.decode(Int64.self, forKey: .duration)
    editedDuration = try c.decodeIfPresent(Int64.self, forKey: .editedDuration) ?? duration
    media = try c.decode(String.self, forKey: .media)
    flattened = try c.decodeIfPresent(Bool.self, forKey: .flattened) ?? false
    status = try c.decode(String.self, forKey: .status)
    width = try c.decodeIfPresent(Int.self, forKey: .width) ?? 0
    height = try c.decodeIfPresent(Int.self, forKey: .height) ?? 0
    fps = try c.decodeIfPresent(Double.self, forKey: .fps) ?? 30.0
    audioRate = try c.decodeIfPresent(Double.self, forKey: .audioRate) ?? 0.0
    channels = try c.decodeIfPresent(Int.self, forKey: .channels) ?? 0
    firstSampleOffsets = try c.decodeIfPresent([String: Double].self, forKey: .firstSampleOffsets)
    trackOffsets = try c.decodeIfPresent([String: Double].self, forKey: .trackOffsets) ?? [:]
    trackIDs = try c.decodeIfPresent([String: Int32].self, forKey: .trackIDs) ?? [:]
    initialLayout = try c.decodeIfPresent(CanvasLayout.self, forKey: .initialLayout)
    edit = try c.decodeIfPresent(EditState.self, forKey: .edit) ?? EditState()
    lastExport = try c.decodeIfPresent(String.self, forKey: .lastExport)
    exportedAt = try c.decodeIfPresent(Double.self, forKey: .exportedAt)
    legacy = try c.decodeIfPresent(String.self, forKey: .legacy)
    thumbnail = try c.decodeIfPresent(String.self, forKey: .thumbnail) ?? "thumbnail.jpg"
    recordingMode = try c.decodeIfPresent(String.self, forKey: .recordingMode)
    script = try c.decodeIfPresent(ProjectScript.self, forKey: .script)
    assets = try c.decodeIfPresent([ProjectAsset].self, forKey: .assets) ?? []
    clips = try c.decodeIfPresent([TimelineClip].self, forKey: .clips) ?? []
    tracks = try c.decodeIfPresent([TimelineTrack].self, forKey: .tracks) ?? []
    groups = try c.decodeIfPresent([ClipGroup].self, forKey: .groups) ?? []
    assetFolders = try c.decodeIfPresent([AssetFolder].self, forKey: .assetFolders) ?? []
    description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
    tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
    customThumbnailPath = try c.decodeIfPresent(String.self, forKey: .customThumbnailPath)
    // Damaged texts must not keep a project from opening.
    publishTexts = try? c.decodeIfPresent(PublishTexts.self, forKey: .publishTexts)
    // Projects saved before this marker existed still hold their assets or clips.
    sourcesAdopted = try c.decodeIfPresent(Bool.self, forKey: .sourcesAdopted)
      ?? (version >= 2 && !(assets.isEmpty && clips.isEmpty))
  }

  func validateYouTubeMetadata() throws {
    guard description.count <= SchemaV2.maxDescriptionChars,
          description.utf8.count <= SchemaV2.maxDescriptionBytes else {
      throw MediaFailure("Project description exceeds maximum length (\(SchemaV2.maxDescriptionChars) chars / \(SchemaV2.maxDescriptionBytes) UTF-8 bytes).")
    }
    guard tags.count <= SchemaV2.maxTagCount else {
      throw MediaFailure("Too many project tags (maximum \(SchemaV2.maxTagCount)).")
    }
    var seen = Set<String>()
    var totalChars = 0
    for tag in tags {
      let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else {
        throw MediaFailure("Project tags must be non-empty.")
      }
      guard trimmed.utf8.count <= SchemaV2.maxTagBytes else {
        throw MediaFailure("Project tag exceeds maximum length (\(SchemaV2.maxTagBytes) UTF-8 bytes).")
      }
      guard seen.insert(trimmed.lowercased()).inserted else {
        throw MediaFailure("Duplicate project tag: \(trimmed).")
      }
      totalChars += trimmed.count
      guard totalChars <= SchemaV2.maxTotalTagsChars else {
        throw MediaFailure("Project tags exceed maximum total length (\(SchemaV2.maxTotalTagsChars) chars).")
      }
    }
    if let customThumbnailPath, !SchemaV2.isValidThumbnailRelativePath(customThumbnailPath) {
      throw MediaFailure("Invalid customThumbnailPath.")
    }
  }

  func validateV2() throws {
    try validateYouTubeMetadata()
    guard assets.count <= SchemaV2.maxAssets else {
      throw MediaFailure("Too many assets (maximum \(SchemaV2.maxAssets)).")
    }
    guard clips.count <= SchemaV2.maxClips else {
      throw MediaFailure("Too many timeline clips (maximum \(SchemaV2.maxClips)).")
    }
    guard assetFolders.count <= SchemaV2.maxAssetFolders else {
      throw MediaFailure("Too many asset folders (maximum \(SchemaV2.maxAssetFolders)).")
    }

    var folderByID: [String: AssetFolder] = [:]
    for folder in assetFolders {
      try folder.validate()
      let key = folder.id.lowercased()
      guard folderByID[key] == nil else {
        throw MediaFailure("Duplicate asset folder identifier: \(folder.id).")
      }
      folderByID[key] = folder
    }
    for (key, folder) in folderByID {
      if let parentId = folder.parentId {
        let parentKey = parentId.lowercased()
        guard parentKey != key else {
          throw MediaFailure("Asset folder '\(folder.name)' cannot be its own parent.")
        }
        guard folderByID[parentKey] != nil else {
          throw MediaFailure("Asset folder '\(folder.name)' references missing parentId: \(parentId).")
        }
      }
    }
    for startKey in folderByID.keys {
      var visited = Set([startKey])
      var current = folderByID[startKey]?.parentId
      while let next = current {
        let nextKey = next.lowercased()
        guard visited.insert(nextKey).inserted else {
          throw MediaFailure("Circular asset folder parent hierarchy detected.")
        }
        current = folderByID[nextKey]?.parentId
      }
    }

    var assetByID: [String: ProjectAsset] = [:]
    for asset in assets {
      try asset.validate()
      if let folderId = asset.folderId, folderByID[folderId.lowercased()] == nil {
        throw MediaFailure("Asset '\(asset.id)' references missing folder: \(folderId).")
      }
      let key = asset.id.lowercased()
      guard assetByID[key] == nil else {
        throw MediaFailure("Duplicate asset identifier: \(asset.id).")
      }
      assetByID[key] = asset
    }

    try TrackRules.validate(tracks, clips)
    var clipByID: [String: TimelineClip] = [:]
    var clipsByTrack: [String: [TimelineClip]] = [:]
    for clip in clips {
      guard let asset = assetByID[clip.assetId.lowercased()] else {
        throw MediaFailure("Clip references missing asset: \(clip.assetId).")
      }
      guard asset.kind != "script" else {
        throw MediaFailure("Clip cannot reference script asset: \(clip.assetId).")
      }
      try clip.validate(asset: asset)
      let key = clip.id.lowercased()
      guard clipByID[key] == nil else {
        throw MediaFailure("Duplicate clip identifier: \(clip.id).")
      }
      clipByID[key] = clip
      clipsByTrack[clip.trackId.lowercased(), default: []].append(clip)
    }

    for track in tracks {
      guard let trackClips = clipsByTrack[track.id.lowercased()] else { continue }
      let ordered = trackClips.sorted {
        if $0.timelineStartMs != $1.timelineStartMs {
          return $0.timelineStartMs < $1.timelineStartMs
        }
        return $0.timelineEndMs < $1.timelineEndMs
      }
      for index in 1..<ordered.count {
        if ordered[index - 1].timelineEndMs > ordered[index].timelineStartMs {
          throw MediaFailure("Overlapping clips on track '\(track.name)' are not allowed.")
        }
      }
    }

    var groupByID: [String: ClipGroup] = [:]
    for group in groups {
      try group.validate()
      let key = group.id.lowercased()
      guard groupByID[key] == nil else {
        throw MediaFailure("Duplicate group identifier: \(group.id).")
      }
      groupByID[key] = group
      for clipID in group.clipIds {
        guard let clip = clipByID[clipID.lowercased()] else {
          throw MediaFailure("Group '\(group.name)' references missing clip: \(clipID).")
        }
        guard clip.groupId?.lowercased() == key else {
          throw MediaFailure("Clip '\(clipID)' does not share groupId with group '\(group.id)'.")
        }
      }
    }

    for clip in clips {
      if let groupId = clip.groupId {
        let key = groupId.lowercased()
        guard let group = groupByID[key] else {
          throw MediaFailure("Clip '\(clip.id)' references missing group: \(groupId).")
        }
        guard group.clipIds.contains(where: { $0.lowercased() == clip.id.lowercased() }) else {
          throw MediaFailure("Group '\(groupId)' does not list member clip '\(clip.id)'.")
        }
      }
    }
  }

  /// Replaces the timeline with the one the primary recording and its edit
  /// describe. Used for new recordings and for v0 and v1 projects.
  mutating func rebuildTimelineFromRecording() {
    let recording = recordingTimeline()
    // The lanes come from `recordingTimeline`, so they are always valid.
    guard let migrated = try? TrackMigration.migrate(recording.clips, projectId: id, layout: edit.layout) else { return }
    version = Self.currentVersion
    assets = recording.assets
    clips = migrated.clips
    tracks = migrated.tracks
    groups = recording.groups
    hideTracksHiddenByLayout()
    sourcesAdopted = !assets.isEmpty
    if !clips.isEmpty {
      editedDuration = computedTimelineDurationMs
    } else if media.isEmpty {
      editedDuration = 0
    }
  }

  /// `edit.ranges` rendering leaves out a screen or camera that the layout hides.
  /// Hiding its track keeps that picture once the clips are rendered instead.
  private mutating func hideTracksHiddenByLayout() {
    var hiddenRoles = Set<String>()
    if !edit.layout.screen.visible { hiddenRoles.insert("screen") }
    if !edit.layout.camera.visible { hiddenRoles.insert("camera") }
    let trackIDs = Set(clips.filter { hiddenRoles.contains($0.sourceRole) }.map { $0.trackId.lowercased() })
    for i in tracks.indices where trackIDs.contains(tracks[i].id.lowercased()) {
      tracks[i].hidden = true
    }
  }

  /// The timeline is still exactly what the primary recording produced.
  private var isUntouchedRecording: Bool {
    guard !media.isEmpty, !clips.isEmpty else { return false }
    var rebuilt = self
    rebuilt.rebuildTimelineFromRecording()
    return rebuilt.assets == assets && rebuilt.clips == clips
      && rebuilt.tracks == tracks && rebuilt.groups == groups
  }

  /// Sets an edit that carries no clips. An untouched recording follows it.
  mutating func setEditWithoutClips(_ next: EditState) {
    let changesTimeline = edit.ranges != next.ranges || edit.visualClips != next.visualClips
      || edit.layout != next.layout
    let follows = changesTimeline && isUntouchedRecording
    edit = next
    if follows { rebuildTimelineFromRecording() }
  }

  /// The clips and tracks would play like the original recording, so `edit`
  /// alone can be rendered with its exact frame boundaries. Names, colors and
  /// ids do not matter.
  var playsLikeRecording: Bool {
    guard !media.isEmpty, !clips.isEmpty else { return false }
    var rebuilt = self
    rebuilt.rebuildTimelineFromRecording()
    if rebuilt.hasSameRendering(as: self) { return true }
    // The master volume can change without the clips.
    rebuilt.edit.volume = 1
    rebuilt.edit.muted = false
    rebuilt.rebuildTimelineFromRecording()
    if rebuilt.hasSameRendering(as: self) { return true }
    // Range cuts and visual clips can also be stored in `edit` alone, with the
    // clips still showing the whole take. `edit` then holds the real cut.
    for volume in [(edit.volume, edit.muted), (1, false)] {
      var whole = self
      whole.edit.volume = volume.0
      whole.edit.muted = volume.1
      whole.edit.ranges = [[0, duration]]
      whole.edit.visualClips = nil
      whole.rebuildTimelineFromRecording()
      if whole.hasSameRendering(as: self) { return true }
    }
    return false
  }

  private func hasSameRendering(as other: MovieProject) -> Bool {
    guard clips.count == other.clips.count, tracks.count == other.tracks.count else { return false }
    return renderedTracks == other.renderedTracks && renderedClips == other.renderedClips
  }

  private var renderedTracks: [TimelineTrack] {
    tracks.map { track in
      TimelineTrack(id: "", kind: track.kind, name: "", hidden: track.hidden, muted: track.muted,
                    solo: track.solo, frame: track.frame)
    }
  }

  /// Clips with ids replaced by what they point at.
  private var renderedClips: [TimelineClip] {
    let paths = Dictionary(assets.map { ($0.id.lowercased(), $0.relativeMediaPath ?? "") }) { first, _ in first }
    let rows = Dictionary(tracks.enumerated().map { ($1.id.lowercased(), "\($0)") }) { first, _ in first }
    return clips.map { clip in
      var clip = clip
      clip.id = ""
      clip.label = nil
      clip.groupId = nil
      clip.assetId = paths[clip.assetId.lowercased()] ?? ""
      clip.trackId = rows[clip.trackId.lowercased()] ?? ""
      return clip
    }
  }

  /// Keeps only the selected part, for exporting a selection. `ranges` is a slice
  /// of `edit.ranges` without clips, and one timeline span with them.
  mutating func select(_ ranges: [[Int64]]) throws {
    guard !clips.isEmpty else {
      edit.ranges = ranges
      return
    }
    guard ranges.count == 1, ranges[0].count == 2, ranges[0][0] >= 0, ranges[0][0] < ranges[0][1] else {
      throw MediaFailure("Empty selection")
    }
    let start = ranges[0][0]
    let end = ranges[0][1]
    if playsLikeRecording {
      var offset: Int64 = 0
      var kept: [[Int64]] = []
      for pair in edit.ranges {
        let from = max(start, offset)
        let to = min(end, offset + pair[1] - pair[0])
        if from < to { kept.append([pair[0] + from - offset, pair[0] + to - offset]) }
        offset += pair[1] - pair[0]
      }
      guard !kept.isEmpty else { throw MediaFailure("Empty selection") }
      edit.ranges = kept
      rebuildTimelineFromRecording()
      return
    }
    clips = clips.compactMap { clip in
      let from = max(start, clip.timelineStartMs)
      let to = min(end, clip.timelineEndMs)
      guard from < to else { return nil }
      var part = clip
      part.sourceStartMs += from - clip.timelineStartMs
      part.sourceEndMs = part.sourceStartMs + (to - from)
      part.timelineStartMs = from - start
      part.timelineEndMs = to - start
      part.groupId = nil
      return part
    }
    groups = []
    guard !clips.isEmpty else { throw MediaFailure("Empty selection") }
  }

  /// Older Mac versions showed webcam-only takes full screen while the project
  /// still had the default layout. Keep that picture.
  private func fillCanvasWithCameraTakes(_ old: [ClipV2]) -> [ClipV2] {
    guard media.isEmpty, edit.layout.camera == CanvasLayout().camera else { return old }
    let takes = Set(assets.filter { $0.kind == "camera_only" }.map { $0.id.lowercased() })
    return old.map { clip in
      guard clip.track == "camera", clip.layerOverride == nil, takes.contains(clip.assetId.lowercased()) else {
        return clip
      }
      var clip = clip
      clip.layerOverride = .fullCanvas(edit.layout, fill: true)
      clip.layerOverride?.shape = "rectangle"
      return clip
    }
  }

  private func recordingTimeline() -> (assets: [ProjectAsset], clips: [ClipV2], groups: [ClipGroup]) {
    var migratedAssets: [ProjectAsset] = []
    var migratedClips: [ClipV2] = []
    var migratedGroups: [ClipGroup] = []

    if !media.isEmpty && duration > 0 {
      let primaryKind: String
      if flattened {
        primaryKind = "flattened_legacy"
      } else if isCameraOnly {
        primaryKind = "camera_only"
      } else if isScreenOnly {
        primaryKind = "screen_only"
      } else {
        primaryKind = "screen_camera"
      }

      var trackMap: [String: AssetTrackInfo] = [:]
      for (role, trackID) in trackIDs where SchemaV2.validAssetTrackRoles.contains(role) {
        let offset = trackOffsets[role] ?? 0.0
        trackMap[role] = AssetTrackInfo(trackID: trackID, offsetSec: offset.isFinite ? offset : 0.0)
      }

      let primaryAssetId = SchemaV2.deterministicUuid("\(id):primary:\(media)")
      let safeLabel = SchemaV2.clampUTF8(name.isEmpty ? "Recording" : name, maxBytes: SchemaV2.maxLabelBytes)
      let safeFps = (fps.isFinite && fps > 0) ? fps : 30.0
      let safeAudioRate = (audioRate.isFinite && audioRate >= 0) ? audioRate : 0.0
      let safeCreated = created.isFinite ? created : 0.0

      let primaryMetadata = (recordingMode != nil || initialLayout != nil)
        ? AssetMetadata(captureMode: recordingMode, initialLayout: initialLayout)
        : nil

      migratedAssets.append(ProjectAsset(
        id: primaryAssetId,
        kind: primaryKind,
        label: safeLabel,
        relativeMediaPath: media,
        mediaDurationMs: duration,
        width: max(0, width),
        height: max(0, height),
        fps: safeFps,
        audioRate: safeAudioRate,
        channels: max(0, channels),
        tracks: trackMap,
        createdAt: safeCreated,
        origin: "recorded",
        metadata: primaryMetadata
      ))

      let hasAudio = channels > 0 || trackIDs["audio"] != nil
      let baseTracks: [String]
      if flattened {
        baseTracks = ["main"]
      } else if isCameraOnly {
        baseTracks = ["camera"] + (hasAudio ? ["audio"] : [])
      } else if isScreenOnly {
        baseTracks = ["screen"] + (hasAudio ? ["audio"] : [])
      } else {
        baseTracks = ["screen", "camera"] + (hasAudio ? ["audio"] : [])
      }

      var cursor: Int64 = 0
      for (rangeIndex, pair) in edit.ranges.enumerated() where pair.count == 2 && pair[1] > pair[0] {
        let s = pair[0]
        let e = pair[1]
        let length = e - s
        let groupId = baseTracks.count > 1
          ? SchemaV2.deterministicUuid("\(id):group:\(rangeIndex):\(s)-\(e)")
          : nil
        var groupClipIds: [String] = []
        for trackRole in baseTracks {
          let clipId = SchemaV2.deterministicUuid("\(id):clip:\(rangeIndex):\(trackRole):\(s)-\(e)")
          groupClipIds.append(clipId)
          let usesProjectAudio = trackRole == "audio" || trackRole == "main"
          let fitMode: String
          switch trackRole {
          case "camera": fitMode = edit.layout.camera.fill ? "fill" : "fit"
          case "screen", "main": fitMode = edit.layout.screen.fill ? "fill" : "fit"
          default: fitMode = "fit"
          }
          migratedClips.append(ClipV2(
            id: clipId,
            assetId: primaryAssetId,
            track: trackRole,
            sourceStartMs: s,
            sourceEndMs: e,
            timelineStartMs: cursor,
            timelineEndMs: cursor + length,
            label: nil,
            groupId: groupId,
            muted: usesProjectAudio ? edit.muted : true,
            volume: usesProjectAudio ? edit.volume : 0.0,
            fitMode: fitMode,
            layerOverride: nil,
            zIndex: trackRole == "camera" ? 1 : 0,
            placeholder: false
          ))
        }
        if let groupId {
          migratedGroups.append(ClipGroup(
            id: groupId,
            name: "Segment \(rangeIndex + 1)",
            clipIds: groupClipIds,
            color: nil,
            createdAt: safeCreated
          ))
        }
        cursor += length
      }
    }

    if let visualClips = edit.visualClips, !visualClips.isEmpty {
      let orderedVisuals = visualClips.sorted {
        if $0.timelineStartMs != $1.timelineStartMs {
          return $0.timelineStartMs < $1.timelineStartMs
        }
        return $0.timelineEndMs < $1.timelineEndMs
      }
      var existingAssetIds = Set(migratedAssets.map { $0.id.lowercased() })
      let safeCreated = created.isFinite ? created : 0.0
      for vc in orderedVisuals {
        let assetId = existingAssetIds.contains(vc.id.lowercased())
          ? SchemaV2.deterministicUuid("\(id):visual-asset:\(vc.id)")
          : vc.id
        existingAssetIds.insert(assetId.lowercased())
        let kind = vc.origin == "ai_generated" ? "ai_video" : "imported_video"
        let metadata = (vc.prompt != nil || vc.transcriptRef != nil)
          ? AssetMetadata(prompt: vc.prompt, transcriptRef: vc.transcriptRef)
          : nil
        migratedAssets.append(ProjectAsset(
          id: assetId,
          kind: kind,
          label: SchemaV2.clampUTF8(vc.label.isEmpty ? "Visual Clip" : vc.label, maxBytes: SchemaV2.maxLabelBytes),
          relativeMediaPath: vc.relativeMediaPath,
          mediaDurationMs: vc.mediaDurationMs,
          width: 0,
          height: 0,
          fps: 30.0,
          audioRate: 0.0,
          channels: 0,
          tracks: [:],
          createdAt: safeCreated,
          origin: vc.origin,
          metadata: metadata
        ))

        var rangeCursor: Int64 = 0
        for (rangeIndex, pair) in edit.ranges.enumerated() where pair.count == 2 && pair[1] > pair[0] {
          let rangeStart = pair[0]
          let rangeEnd = pair[1]
          let segStart = max(vc.timelineStartMs, rangeStart)
          let segEnd = min(vc.timelineEndMs, rangeEnd)
          if segEnd > segStart {
            let offsetInClip = segStart - vc.timelineStartMs
            let srcStart = vc.sourceStartMs + offsetInClip
            let srcEnd = srcStart + (segEnd - segStart)
            let tlStart = rangeCursor + (segStart - rangeStart)
            let tlEnd = rangeCursor + (segEnd - rangeStart)
            let overlayId = SchemaV2.deterministicUuid("\(id):overlay:\(vc.id):\(rangeIndex):\(segStart)-\(segEnd)")
            migratedClips.append(ClipV2(
              id: overlayId,
              assetId: assetId,
              track: "overlay",
              sourceStartMs: srcStart,
              sourceEndMs: srcEnd,
              timelineStartMs: tlStart,
              timelineEndMs: tlEnd,
              label: vc.label.isEmpty ? nil : SchemaV2.clampUTF8(vc.label, maxBytes: SchemaV2.maxLabelBytes),
              groupId: nil,
              muted: vc.muted,
              volume: vc.volume,
              fitMode: vc.fitMode,
              layerOverride: nil,
              zIndex: 10,
              placeholder: false
            ))
          }
          rangeCursor += (rangeEnd - rangeStart)
        }
      }
    }

    return (migratedAssets, migratedClips, migratedGroups)
  }

  static func decode(_ data: Data) throws -> Self {
    let header = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    guard let rawVersion = header?["version"] as? Int, (0...currentVersion).contains(rawVersion) else {
      throw MediaFailure("Unsupported project schema. Update RECedit before opening this project.")
    }
    var json = header!
    if rawVersion == 0 {
      json["version"] = 1
      json["thumbnail"] = "thumbnail.jpg"
      json["editedDuration"] = json["duration"]
    }
    var oldClips: [ClipV2] = []
    if rawVersion == 2, let list = json.removeValue(forKey: "clips"), !(list is NSNull) {
      oldClips = try JSONDecoder().decode([ClipV2].self, from: JSONSerialization.data(withJSONObject: list))
    }
    var project = try JSONDecoder().decode(Self.self, from: JSONSerialization.data(withJSONObject: json))
    if rawVersion == 2 {
      let migrated = try TrackMigration.migrate(
        project.fillCanvasWithCameraTakes(oldClips), projectId: project.id, layout: project.edit.layout)
      project.version = currentVersion
      project.clips = migrated.clips
      project.tracks = migrated.tracks
      // Other v2 projects were drawn from their clips, which ignored this setting.
      var hidden = project
      hidden.hideTracksHiddenByLayout()
      if !EditComposition.usesMultiAssetTimeline(hidden) { project = hidden }
    }
    let validMedia: Bool
    if project.media.isEmpty {
      validMedia = rawVersion >= 2
    } else {
      validMedia = project.media.hasPrefix("Media/")
        && project.media.split(separator: "/").count == 2
        && !project.media.contains("..")
        && !project.media.contains("\\")
    }
    guard UUID(uuidString: project.id) != nil,
          validMedia,
          project.thumbnail == "thumbnail.jpg",
          project.duration >= 0,
          project.recordingMode == nil
            || project.recordingMode == "screen_camera"
            || project.recordingMode == "screen_only"
            || project.recordingMode == "camera_only" else {
      throw MediaFailure("Invalid project metadata.")
    }
    try project.script?.validate()
    if project.status == "ready" {
      try project.edit.validate(project.duration, allowEmptyRanges: project.allowsEmptyRanges)
      if rawVersion < 2 {
        project.rebuildTimelineFromRecording()
      }
      try project.validateV2()
      project.editedDuration = project.editedLengthMs
    } else if rawVersion < 2 {
      project.rebuildTimelineFromRecording()
      try project.validateV2()
    } else {
      try project.validateV2()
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
          flattened || (isCameraOnly || isScreenOnly ? !audio.isEmpty : (video.count >= 2 && !audio.isEmpty)) else {
      throw MediaFailure("Movie is incomplete or unreadable. Reveal its folder to inspect the original files.")
    }
    let dimensions = try await first.load(.naturalSize).applying(first.load(.preferredTransform))
    width = Int(abs(dimensions.width))
    height = Int(abs(dimensions.height))
    fps = Double(try await first.load(.nominalFrameRate))
    duration = Int64((length.seconds * 1000).rounded(.down))
    if edit.ranges.isEmpty { edit.ranges = [[0, duration]] }
    try edit.validate(duration)
    editedDuration = editedLengthMs
    if flattened {
      edit.layout.width = Double(max(64, width))
      edit.layout.height = Double(max(64, height))
      edit.layout.screen = LayerStyle(x: 0, y: 0, width: edit.layout.width, height: edit.layout.height, radius: 0)
      edit.layout.camera.visible = false
    }
    let tracks: [(String, AVAssetTrack?)]
    if flattened || isScreenOnly {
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
    if assets.isEmpty && clips.isEmpty && !sourcesAdopted {
      rebuildTimelineFromRecording()
    }
  }
}
