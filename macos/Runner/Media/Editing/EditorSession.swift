import AVFoundation
import FlutterMacOS

@MainActor
final class EditorSession {
  private let storage: ProjectStorageService
  let texture: PreviewTexture
  let url: URL
  let folder: URL
  let player = AVPlayer()
  private var output: AVPlayerItemVideoOutput?
  private var timer: Timer?
  private var debounce: Task<Void, Never>?
  private(set) var project: MovieProject
  private(set) var timeline: EditComposition
  private(set) var revision: Int64 = 0
  private var stored: Int64 = 0
  private var saveError: String?
  private var speed: Float = 1
  private var lastFrame: CMTime = .invalid
  private var usesV2Save = false
  private var preferClips = false
  private var virtualTime: CMTime = .zero
  private var virtualPlaying = false
  private var virtualLastTick: Date?
  private let staticRenderer = MultiAssetFrameRenderer()
  var export: MovieExport?

  init(
    _ project: MovieProject,
    url: URL,
    timeline: EditComposition,
    registry: FlutterTextureRegistry,
    storage: ProjectStorageService = .shared,
    projectFolder: URL? = nil
  ) {
    self.storage = storage
    self.project = project
    self.timeline = timeline
    self.url = url
    self.folder = projectFolder ?? (project.media.isEmpty
      ? url
      : url.deletingLastPathComponent().deletingLastPathComponent())
    self.usesV2Save = project.media.isEmpty || EditComposition.usesMultiAssetTimeline(project)
    texture = PreviewTexture(registry)
    install(at: .zero)
    timer = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.display() }
    }
  }

  private var quality = 720
  func setQuality(_ value: Int) throws {
    guard [360, 540, 720, 1080].contains(value) else { throw MediaFailure("Unsupported quality.") }
    quality = value
    install(at: currentPosition())
  }

  /// Without video or sound there is no media to play, so the session keeps the time itself.
  /// Pictures with sound follow the player, like a movie, until the last sound has ended.
  private var usesVirtualClock: Bool {
    timeline.hasNoVideoTracks && (timeline.audioTracks.isEmpty || soundEnded)
  }
  private var soundEnded = false
  private var endObserver: NSObjectProtocol?

  /// A composition cannot end with empty time, so the player stops at the last sound. Any
  /// pictures after it are played by the virtual clock.
  private func watchEndOfSound(_ item: AVPlayerItem) {
    endObserver = NotificationCenter.default.addObserver(
      forName: .AVPlayerItemDidPlayToEndTime,
      object: item,
      queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, self.player.currentItem === item, self.timeline.asset.duration < self.timeline.duration else { return }
        self.soundEnded = true
        self.virtualTime = self.timeline.asset.duration
        self.virtualPlaying = true
        self.virtualLastTick = Date()
      }
    }
  }

  private func stopWatchingSound() {
    if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    endObserver = nil
  }

  private func currentPosition() -> CMTime {
    if usesVirtualClock {
      return virtualTime
    }
    let t = player.currentTime()
    return t.isNumeric ? t : .zero
  }

  private func renderStaticFrame(at time: CMTime) {
    let activeEdit = previewEdit ?? project.edit
    let size = activeEdit.layout.size(shortSide: quality)
    let layers = timeline.activeMultiLayers(at: time)
    do {
      let buffer = try staticRenderer.makePixelBuffer(size: size)
      try staticRenderer.draw(
        activeEdit.layout,
        layers: layers.map { ($0, nil) },
        into: buffer
      )
      lastFrame = time
      texture.publish(buffer)
    } catch {
      saveError = error.localizedDescription
    }
  }

  private func install(at time: CMTime) {
    let activeEdit = previewEdit ?? project.edit
    soundEnded = false
    stopWatchingSound()
    if usesVirtualClock {
      player.pause()
      player.replaceCurrentItem(with: nil)
      output = nil
      let clamped = max(.zero, min(timeline.duration, time))
      virtualTime = clamped
      virtualPlaying = false
      virtualLastTick = nil
      renderStaticFrame(at: clamped)
      return
    }
    let playing = player.rate != 0
    virtualPlaying = false
    virtualLastTick = nil
    let item = AVPlayerItem(asset: timeline.asset)
    item.audioMix = timeline.mix(activeEdit)
    if timeline.hasNoVideoTracks {
      output = nil
      player.replaceCurrentItem(with: item)
      watchEndOfSound(item)
      seek(time)
      if playing { player.rate = speed }
      return
    }
    item.videoComposition = timeline.video(
      activeEdit.layout,
      height: quality,
      fps: max(1, Int(max(1, project.fps).rounded()))
    )
    let video = AVPlayerItemVideoOutput(pixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    ])
    item.add(video)
    output = video
    player.replaceCurrentItem(with: item)
    lastFrame = .invalid
    seek(time)
    if playing { player.rate = speed }
  }

  private func display() {
    if usesVirtualClock {
      if virtualPlaying && timeline.duration > .zero {
        let now = Date()
        let dt = virtualLastTick.map { now.timeIntervalSince($0) } ?? (1.0 / 30.0)
        virtualLastTick = now
        let next = virtualTime + CMTime(seconds: dt * Double(speed), preferredTimescale: 1000)
        if next >= timeline.duration {
          virtualTime = timeline.duration
          virtualPlaying = false
          virtualLastTick = nil
        } else {
          virtualTime = max(.zero, next)
        }
        renderStaticFrame(at: virtualTime)
      }
      return
    }
    let time = player.currentTime()
    if timeline.hasNoVideoTracks {
      if player.rate != 0, time.isNumeric { renderStaticFrame(at: min(time, timeline.duration)) }
      return
    }
    guard time.isNumeric,
          let output,
          output.hasNewPixelBuffer(forItemTime: time),
          let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) else { return }
    lastFrame = time
    texture.publish(buffer)
  }

  private func seek(_ time: CMTime) {
    let soundEnd = timeline.asset.duration
    soundEnded = timeline.hasNoVideoTracks && !timeline.audioTracks.isEmpty
      && soundEnd < timeline.duration && time >= soundEnd
    if usesVirtualClock {
      let clamped = max(.zero, min(timeline.duration, time))
      virtualTime = clamped
      renderStaticFrame(at: clamped)
      return
    }
    let limit = max(.zero, timeline.duration - CMTime(value: 1, timescale: 1000))
    let target = max(.zero, min(limit, time))
    player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    if timeline.hasNoVideoTracks { renderStaticFrame(at: target) }
  }

  private var original: EditComposition?
  private var previewEdit: EditState?
  var previewing: Bool { original != nil }

  func preview(_ candidate: EditState?) async throws {
    try await preview(payload: candidate.map { EditPayload(edit: $0, assets: nil, clips: nil, tracks: nil, groups: nil, assetFolders: nil) })
  }

  /// Builds a timeline and its sound mix off the main thread.
  private nonisolated static func build(
    _ project: MovieProject,
    _ url: URL,
    folder: URL,
    preferClips: Bool,
    sound: EditState
  ) async throws -> EditComposition {
    try await EditComposition.make(project, url, projectFolder: folder, preferClips: preferClips)
      .preparingMix(for: sound)
  }

  func preview(payload candidate: EditPayload?) async throws {
    guard export == nil else { throw MediaFailure("Export in progress.") }
    player.pause()
    virtualPlaying = false
    if let candidate {
      let version = revision
      var draft = project
      var edit = project.edit
      edit.ranges = candidate.edit.ranges
      edit.layout = candidate.edit.layout
      edit.visualClips = candidate.edit.visualClips
      if candidate.clips == nil {
        draft.setEditWithoutClips(edit)
      } else {
        draft.edit = edit
      }
      if let assets = candidate.assets { draft.assets = assets }
      if let clips = candidate.clips { draft.clips = clips }
      if let tracks = candidate.tracks { draft.tracks = tracks }
      if let groups = candidate.groups { draft.groups = groups }
      if let assetFolders = candidate.assetFolders { draft.assetFolders = assetFolders }
      let temporary = try await Self.build(
        draft,
        url,
        folder: folder,
        preferClips: candidate.clips != nil || preferClips,
        sound: candidate.edit
      )
      guard revision == version, export == nil else { throw MediaFailure("Stale preview.") }
      if original == nil { original = timeline }
      timeline = temporary
      previewEdit = candidate.edit
    } else if let original {
      timeline = original
      self.original = nil
      previewEdit = nil
    }
    install(at: .zero)
  }

  func apply(_ edit: EditState, number: Int64) async throws {
    try await apply(EditPayload(edit: edit, assets: nil, clips: nil, tracks: nil, groups: nil, assetFolders: nil), number: number)
  }

  func apply(_ payload: EditPayload, number: Int64) async throws {
    guard !previewing, export == nil else { throw MediaFailure("Close preview or export first.") }
    guard number > revision else { return }

    let edit = payload.edit
    let hasV2Fields = payload.assets != nil || payload.clips != nil || payload.tracks != nil
      || payload.groups != nil || payload.assetFolders != nil
    var next = project
    if let assets = payload.assets { next.assets = assets }
    if let clips = payload.clips { next.clips = clips }
    if let tracks = payload.tracks { next.tracks = tracks }
    if let groups = payload.groups { next.groups = groups }
    if let assetFolders = payload.assetFolders { next.assetFolders = assetFolders }
    if hasV2Fields {
      next.version = MovieProject.currentVersion
      try next.validateV2()
    }

    try edit.validate(next.duration, allowEmptyRanges: next.allowsEmptyRanges)
    if next.flattened && edit.layout != next.edit.layout {
      throw MediaFailure("This movie is flattened.")
    }

    let assetsChanged = payload.assets != nil && payload.assets != project.assets
    let clipsChanged = payload.clips != nil && payload.clips != project.clips
    let tracksChanged = payload.tracks != nil && payload.tracks != project.tracks
    let groupsChanged = payload.groups != nil && payload.groups != project.groups
    let rangesChanged = project.edit.ranges != edit.ranges
    let visualClipsChanged = project.edit.visualClips != edit.visualClips
    let layoutChanged = project.edit.layout != edit.layout
    let audioMixChanged = project.edit.volume != edit.volume || project.edit.muted != edit.muted || groupsChanged
    let nextPreferClips = preferClips || clipsChanged || (hasV2Fields && !next.clips.isEmpty)

    if payload.clips == nil {
      next.setEditWithoutClips(edit)
    } else {
      next.edit = edit
    }
    next.editedDuration = next.editedLengthMs

    let clipStructureChanged = clipsChanged && !Self.onlyClipStylesChanged(project.clips, next.clips)
    let pictureChanged = tracksChanged || (clipsChanged && !clipStructureChanged)
    // Sound is part of the composition, so a track mute or solo needs a new one.
    let soundChanged = (tracksChanged || clipsChanged) && Self.audibleIDs(project) != Self.audibleIDs(next)
    let leavesRecording = !timeline.isMultiAsset && EditComposition.usesMultiAssetTimeline(next)
    let shouldRebuild = rangesChanged || visualClipsChanged || clipStructureChanged || assetsChanged
      || soundChanged || leavesRecording
    if shouldRebuild {
      let updated = try await Self.build(
        next,
        url,
        folder: folder,
        preferClips: nextPreferClips,
        sound: next.edit
      )
      guard number > revision else { return }
      let position = currentPosition()
      timeline = updated
      project = next
      preferClips = nextPreferClips
      usesV2Save = usesV2Save || hasV2Fields || next.media.isEmpty || updated.isMultiAsset
      install(at: position)
    } else {
      if pictureChanged && timeline.isMultiAsset {
        timeline = timeline.withUpdatedPicture(tracks: next.tracks, clips: next.clips)
      }
      project = next
      if layoutChanged || pictureChanged {
        if timeline.hasNoVideoTracks {
          renderStaticFrame(at: currentPosition())
        } else {
          player.currentItem?.videoComposition = timeline.video(
            edit.layout,
            height: quality,
            fps: max(1, Int(max(1, project.fps).rounded()))
          )
          if player.rate == 0 { seek(player.currentTime()) }
        }
      }
      if audioMixChanged {
        player.currentItem?.audioMix = timeline.mix(edit)
      }
      if hasV2Fields {
        usesV2Save = true
      }
    }

    revision = number
    saveError = nil
    debounce?.cancel()
    debounce = Task { [weak self] in
      do {
        try await Task.sleep(for: .milliseconds(450))
        try await self?.flush()
      } catch is CancellationError {} catch {
        self?.saveError = error.localizedDescription
      }
    }
  }

  private static func audibleIDs(_ project: MovieProject) -> Set<String> {
    Set(TrackRules.audibleClips(project.tracks, project.clips).map(\.id))
  }

  /// Moving a clip to another track is a style change here: its media stays put.
  private static func onlyClipStylesChanged(_ a: [TimelineClip], _ b: [TimelineClip]) -> Bool {
    guard a.count == b.count else { return false }
    for (lhs, rhs) in zip(a, b) {
      if lhs.id != rhs.id ||
         lhs.assetId != rhs.assetId ||
         lhs.sourceRole != rhs.sourceRole ||
         lhs.sourceStartMs != rhs.sourceStartMs ||
         lhs.sourceEndMs != rhs.sourceEndMs ||
         lhs.timelineStartMs != rhs.timelineStartMs ||
         lhs.timelineEndMs != rhs.timelineEndMs ||
         lhs.muted != rhs.muted ||
         lhs.volume != rhs.volume ||
         lhs.placeholder != rhs.placeholder {
        return false
      }
    }
    return true
  }

  /// Syncs an externally mutated project (e.g. after asset upload, import, recording,
  /// placeholder creation, or deletion) and rebuilds the live composition cleanly.
  func syncProject(_ updated: MovieProject) async throws {
    guard export == nil else { return }
    let position = currentPosition()
    let nextPreferClips = preferClips || updated.media.isEmpty || EditComposition.usesMultiAssetTimeline(updated)
    let rebuilt = try await Self.build(
      updated,
      url,
      folder: folder,
      preferClips: nextPreferClips,
      sound: updated.edit
    )
    project = updated
    timeline = rebuilt
    preferClips = nextPreferClips
    usesV2Save = true
    original = nil
    previewEdit = nil
    install(at: position)
  }

  func updateScript(_ script: ProjectScript?) {
    project.script = script
    project.modified = script?.updatedAt ?? Date().timeIntervalSince1970
  }

  func updateMetadata(name: String?, description: String?, tags: [String]?) {
    if let name {
      let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty { project.name = trimmed }
    }
    if let description {
      project.description = description
    }
    if let tags {
      project.tags = SchemaV2.normalizeTags(tags)
    }
    project.modified = Date().timeIntervalSince1970
  }

  func updatePublishTexts(_ texts: PublishTexts?) {
    project.publishTexts = texts
    project.modified = Date().timeIntervalSince1970
  }

  func updateCustomThumbnail(_ path: String?) {
    project.customThumbnailPath = path
    project.modified = Date().timeIntervalSince1970
  }

  func flush() async throws {
    guard stored < revision else { return }
    let saving = revision
    do {
      if usesV2Save || project.media.isEmpty || EditComposition.usesMultiAssetTimeline(project) {
        try await storage.saveProject(project, id: project.id)
      } else {
        try await storage.save(project.id, edit: project.edit)
      }
      stored = max(stored, saving)
      saveError = nil
    } catch {
      saveError = error.localizedDescription
      throw error
    }
  }

  func command(_ action: EditorAction, _ value: Double) {
    if usesVirtualClock {
      switch action {
      case .playPause:
        if virtualPlaying {
          virtualPlaying = false
          virtualLastTick = nil
        } else if timeline.duration > .zero {
          if virtualTime >= timeline.duration {
            seek(.zero)
            // The start has sound again, so the player takes over.
            if !usesVirtualClock {
              player.rate = speed
              return
            }
          }
          virtualPlaying = true
          virtualLastTick = Date()
        }
      case .seek:
        virtualPlaying = false
        virtualLastTick = nil
        seek(CMTime(seconds: max(0, value / 1000.0), preferredTimescale: 1000))
      case .rate:
        speed = Float(max(0.1, value))
      case .mute:
        player.isMuted = value > 0
      default:
        break
      }
      return
    }
    switch action {
    case .playPause:
      if player.rate == 0 {
        if player.currentTime() >= timeline.duration - CMTime(value: 1, timescale: 60) { seek(.zero) }
        player.rate = speed
      } else {
        player.pause()
      }
    case .seek:
      player.pause()
      let rate = project.fps > 0 ? project.fps : 30
      let frame = (value * rate / 1000).rounded()
      seek(CMTime(seconds: frame / rate, preferredTimescale: 60000))
    case .rate:
      speed = Float(value)
      if player.rate != 0 { player.rate = speed }
    case .mute:
      player.isMuted = value > 0
    default:
      break
    }
  }

  func status() throws -> String {
    let seconds = currentPosition().seconds
    let playing = usesVirtualClock ? virtualPlaying : (player.rate != 0)
    let errorMsg = usesVirtualClock ? "" : (player.currentItem?.error?.localizedDescription ?? "")
    let data: [String: Any] = [
      "position": seconds.isFinite ? Int(seconds * 1000) : 0,
      "playing": playing,
      "saved": stored,
      "progress": export?.progress ?? 0,
      "saveError": saveError ?? "",
      "error": errorMsg,
      "rendered": lastFrame.isValid,
      "isEmpty": timeline.isEmpty,
    ]
    return String(decoding: try JSONSerialization.data(withJSONObject: data), as: UTF8.self)
  }

  func close() {
    debounce?.cancel()
    timer?.invalidate()
    virtualPlaying = false
    stopWatchingSound()
    player.pause()
    player.replaceCurrentItem(with: nil)
    output = nil
    texture.unregister()
  }
}

/// Native AVPlayer + FlutterTexture player for smooth video & audio preview of a single project asset.
@MainActor
final class AssetPreviewSession {
  let texture: PreviewTexture
  let player = AVPlayer()
  private var output: AVPlayerItemVideoOutput?
  private var timer: Timer?
  private var duration: CMTime = .zero
  private var endObserver: NSObjectProtocol?
  private var ended = false
  private var lastError: String = ""

  private init(
    item: AVPlayerItem,
    output: AVPlayerItemVideoOutput,
    duration: CMTime,
    registry: FlutterTextureRegistry
  ) {
    self.texture = PreviewTexture(registry)
    self.output = output
    self.duration = duration
    item.add(output)
    player.replaceCurrentItem(with: item)
    player.automaticallyWaitsToMinimizeStalling = false
    endObserver = NotificationCenter.default.addObserver(
      forName: .AVPlayerItemDidPlayToEndTime,
      object: item,
      queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.ended = true
        self?.player.pause()
      }
    }
    timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.display() }
    }
    display()
  }

  static func open(
    fileURL: URL,
    registry: FlutterTextureRegistry
  ) async throws -> (session: AssetPreviewSession, metadataJson: String) {
    let source = await EditAssetCache.shared.asset(for: fileURL)
    let videoTracks = try await source.loadTracks(withMediaType: .video)
    let audioTracks = try await source.loadTracks(withMediaType: .audio)
    let rawDuration = try await source.load(.duration)
    let hasVideo = !videoTracks.isEmpty
    let hasAudio = !audioTracks.isEmpty
    guard hasVideo || hasAudio else {
      throw MediaFailure("This asset has no playable video or audio tracks.")
    }

    let composition = AVMutableComposition()
    var renderSize = CGSize(width: 1280, height: 720)
    var frameDuration = CMTime(value: 1, timescale: 30)
    var primaryCompVideo: AVMutableCompositionTrack?
    var orientedTransform: CGAffineTransform = .identity

    if let video = videoTracks.first {
      let timeRange = try await video.load(.timeRange)
      let natSize = try await video.load(.naturalSize)
      let prefTransform = try await video.load(.preferredTransform)
      let nominalRate = try await video.load(.nominalFrameRate)
      if nominalRate.isFinite && nominalRate > 1 {
        frameDuration = CMTime(seconds: 1.0 / Double(min(60, nominalRate)), preferredTimescale: 60000)
      }
      let rect = CGRect(origin: .zero, size: natSize).applying(prefTransform)
      let w = max(2, Int((abs(rect.width) / 2).rounded()) * 2)
      let h = max(2, Int((abs(rect.height) / 2).rounded()) * 2)
      renderSize = CGSize(width: w, height: h)
      // Shift transformed origin cleanly back to (0, 0).
      orientedTransform = prefTransform.concatenating(
        CGAffineTransform(translationX: -rect.origin.x, y: -rect.origin.y)
      )
      if let compVideo = composition.addMutableTrack(
        withMediaType: .video,
        preferredTrackID: kCMPersistentTrackID_Invalid
      ) {
        let insertDur = timeRange.duration.isValid && timeRange.duration > .zero
          ? timeRange.duration
          : rawDuration
        try compVideo.insertTimeRange(
          CMTimeRange(start: timeRange.start, duration: insertDur),
          of: video,
          at: .zero
        )
        primaryCompVideo = compVideo
      }
    }

    if let audio = audioTracks.first,
       let compAudio = composition.addMutableTrack(
         withMediaType: .audio,
         preferredTrackID: kCMPersistentTrackID_Invalid
       ) {
      let timeRange = try await audio.load(.timeRange)
      let insertDur = timeRange.duration.isValid && timeRange.duration > .zero
        ? timeRange.duration
        : rawDuration
      try? compAudio.insertTimeRange(
        CMTimeRange(start: timeRange.start, duration: insertDur),
        of: audio,
        at: .zero
      )
    }

    let finalDuration = composition.duration.isValid && composition.duration > .zero
      ? composition.duration
      : rawDuration
    let item = AVPlayerItem(asset: composition)

    if let compVideo = primaryCompVideo, finalDuration > .zero {
      let videoComp = AVMutableVideoComposition()
      videoComp.renderSize = renderSize
      videoComp.frameDuration = frameDuration
      let instruction = AVMutableVideoCompositionInstruction()
      instruction.timeRange = CMTimeRange(start: .zero, duration: finalDuration)
      let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: compVideo)
      layer.setTransform(orientedTransform, at: .zero)
      instruction.layerInstructions = [layer]
      videoComp.instructions = [instruction]
      item.videoComposition = videoComp
    }

    let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    ])
    let session = AssetPreviewSession(
      item: item,
      output: output,
      duration: finalDuration,
      registry: registry
    )
    // Start playback cleanly right on open so frames render immediately.
    session.player.play()

    let durationMs = finalDuration.seconds.isFinite ? max(0, Int((finalDuration.seconds * 1000).rounded())) : 0
    let meta: [String: Any] = [
      "textureId": session.texture.id,
      "durationMs": durationMs,
      "width": Int(renderSize.width),
      "height": Int(renderSize.height),
      "hasVideo": hasVideo,
      "hasAudio": hasAudio,
      "positionMs": 0,
      "playing": true,
      "muted": false,
      "volume": 1.0,
    ]
    let json = String(decoding: try JSONSerialization.data(withJSONObject: meta), as: UTF8.self)
    return (session, json)
  }

  private func display() {
    guard let output else { return }
    let time = player.currentTime()
    guard time.isNumeric else { return }
    if output.hasNewPixelBuffer(forItemTime: time),
       let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) {
      texture.publish(buffer)
    }
  }

  func command(_ action: String, value: Double) {
    switch action {
    case "playPause":
      if player.rate == 0 {
        if ended || (duration > .zero && player.currentTime() >= duration - CMTime(value: 1, timescale: 30)) {
          ended = false
          player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        }
        player.play()
      } else {
        player.pause()
      }
    case "play":
      if ended || (duration > .zero && player.currentTime() >= duration - CMTime(value: 1, timescale: 30)) {
        ended = false
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
      }
      player.play()
    case "pause":
      player.pause()
    case "seek":
      ended = false
      let targetMs = max(0, value)
      let limit = max(.zero, duration - CMTime(value: 1, timescale: 1000))
      let target = max(.zero, min(limit, CMTime(seconds: targetMs / 1000.0, preferredTimescale: 60000)))
      player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
        MainActor.assumeIsolated { self?.display() }
      }
    case "volume":
      player.volume = Float(min(1, max(0, value)))
      if value > 0 && player.isMuted { player.isMuted = false }
    case "mute":
      player.isMuted = value > 0
    default:
      break
    }
  }

  func status() throws -> String {
    let seconds = player.currentTime().seconds
    let durSeconds = duration.seconds
    let err = player.currentItem?.error?.localizedDescription ?? lastError
    let data: [String: Any] = [
      "positionMs": seconds.isFinite ? max(0, Int((seconds * 1000).rounded())) : 0,
      "durationMs": durSeconds.isFinite ? max(0, Int((durSeconds * 1000).rounded())) : 0,
      "playing": player.rate != 0,
      "muted": player.isMuted,
      "volume": Double(player.volume),
      "ended": ended,
      "error": err,
    ]
    return String(decoding: try JSONSerialization.data(withJSONObject: data), as: UTF8.self)
  }

  func close() {
    timer?.invalidate()
    timer = nil
    if let endObserver {
      NotificationCenter.default.removeObserver(endObserver)
      self.endObserver = nil
    }
    player.pause()
    player.replaceCurrentItem(with: nil)
    output = nil
    texture.unregister()
  }
}
