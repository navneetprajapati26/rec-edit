import AVFoundation
import FlutterMacOS

@MainActor
final class EditorSession {
  private let storage: ProjectStorageService
  let texture: PreviewTexture
  let url: URL
  let player = AVPlayer()
  private var output: AVPlayerItemVideoOutput?
  private var timer: Timer?
  private var debounce: Task<Void,Never>?
  private(set) var project: MovieProject
  private(set) var timeline: EditComposition
  private(set) var revision: Int64 = 0
  private var stored: Int64 = 0
  private var saveError: String?
  private var speed: Float = 1
  private var lastFrame: CMTime = .invalid
  var export: MovieExport?

  init(_ project: MovieProject, url: URL, timeline: EditComposition, registry: FlutterTextureRegistry, storage: ProjectStorageService = .shared) {
    self.storage = storage
    self.project = project
    self.timeline = timeline
    self.url = url
    texture = PreviewTexture(registry)
    install(at: .zero)
    timer = Timer.scheduledTimer(withTimeInterval: 1/30, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.display() }
    }
  }

  private func install(at time: CMTime) {
    let playing = player.rate != 0
    let item = AVPlayerItem(asset: timeline.asset)
    item.videoComposition = timeline.video(project.edit.layout,height: 720, fps: max(1, Int(project.fps.rounded())))
    item.audioMix = timeline.mix(project.edit)
    let video = AVPlayerItemVideoOutput(pixelBufferAttributes:
      [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    item.add(video)
    output = video
    player.replaceCurrentItem(with: item)
    lastFrame = .invalid
    seek(time)
    if playing { player.rate = speed }
  }

  private func display() {
    let time = player.currentTime()
    guard time.isNumeric, let output, output.hasNewPixelBuffer(forItemTime: time),
          let buffer = output.copyPixelBuffer(forItemTime: time,itemTimeForDisplay: nil) else { return }
    lastFrame = time
    texture.publish(buffer)
  }

  private func seek(_ time: CMTime) {
    let limit = max(.zero,timeline.duration - CMTime(value: 1,timescale: 1000))
    player.seek(to: max(.zero,min(limit,time)),toleranceBefore: .zero,toleranceAfter: .zero)
  }

  func apply(_ edit: EditState, number: Int64) async throws {
    guard number > revision, export == nil else { return }
    try edit.validate(project.duration)
    if project.flattened && edit.layout != project.edit.layout { throw MediaFailure("This movie is flattened.") }
    var next = project
    next.edit = edit
    next.editedDuration = edit.duration
    if project.edit.ranges != edit.ranges {
      let updated = try await EditComposition.make(next,url)
      guard number > revision else { return }
      timeline = updated
      project = next
      install(at: player.currentTime())
    } else {
      if project.edit.layout != edit.layout {
        player.currentItem?.videoComposition = timeline.video(edit.layout,height: 720, fps: max(1, Int(project.fps.rounded())))
        if player.rate == 0 { seek(player.currentTime()) }
      }
      if project.edit.volume != edit.volume || project.edit.muted != edit.muted {
        player.currentItem?.audioMix = timeline.mix(edit)
      }
      project = next
    }
    revision = number
    saveError = nil
    debounce?.cancel()
    debounce = Task { [weak self] in
      do {
        try await Task.sleep(for: .milliseconds(450))
        try await self?.flush()
      } catch is CancellationError {} catch { self?.saveError = error.localizedDescription }
    }
  }

  func flush() async throws {
    guard stored < revision else { return }
    let saving = revision
    do {
      try await storage.save(project.id, edit: project.edit)
      stored = max(stored,saving)
      saveError = nil
    } catch {
      saveError = error.localizedDescription
      throw error
    }
  }

  func command(_ action: EditorAction,_ value: Double) {
    switch action {
    case .playPause:
      if player.rate == 0 {
        if player.currentTime() >= timeline.duration - CMTime(value: 1,timescale: 60) { seek(.zero) }
        player.rate = speed
      } else { player.pause() }
    case .seek:
      player.pause()
      let rate = project.fps > 0 ? project.fps : 30
      let frame = (value * rate / 1000).rounded()
      seek(CMTime(seconds: frame / rate, preferredTimescale: 60000))
    case .rate:
      speed = Float(value)
      if player.rate != 0 { player.rate = speed }
    case .mute: player.isMuted = value > 0
    default: break
    }
  }

  func status() throws -> String {
    let seconds = player.currentTime().seconds
    let data: [String:Any] = ["position": seconds.isFinite ? Int(seconds*1000) : 0,
      "playing": player.rate != 0, "saved": stored, "progress": export?.progress ?? 0,
      "saveError": saveError ?? "", "error": player.currentItem?.error?.localizedDescription ?? "",
      "rendered": lastFrame.isValid]
    return String(decoding: try JSONSerialization.data(withJSONObject: data),as: UTF8.self)
  }

  func close() {
    debounce?.cancel()
    timer?.invalidate()
    player.pause()
    player.replaceCurrentItem(with: nil)
    output = nil
    texture.unregister()
  }
}
