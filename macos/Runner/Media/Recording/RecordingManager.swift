import FlutterMacOS
import AppKit

// Lifecycle mutations are serialized on the main actor. The capture delegates never wait for it.
@MainActor
final class RecordingManager {
  private let callbacks: RecorderFlutterApi
  private let registry: FlutterTextureRegistry
  let player = PlayerFactory()
  private var texture: PreviewTexture?
  private var devices: CameraCaptureManager?
  private var screen: ScreenCaptureManager?
  private var frames: FrameSynchronizer?
  private var stopButton: NSStatusItem?
  private var activity: NSObjectProtocol?
  private(set) var current: RecordingResult?
  private var state = RecorderState.idle
  private var duration: Int64 = 0
  private var changing = false
  private var sendingMeter = false
  private var pendingFailure: String?

  init(_ callbacks: RecorderFlutterApi, _ registry: FlutterTextureRegistry) {
    self.callbacks = callbacks
    self.registry = registry
    player.report = { [weak self] message in
      Task { @MainActor in
        guard let self, self.state == .playback else { return }
        try? await self.callbacks.onRecordingError(error: RecordingError(message: message, stage: .playback))
      }
    }
  }

  var status: RecordingStatus {
    RecordingStatus(state: state, durationMs: duration, textureId: texture?.id)
  }

  nonisolated static func allows(_ from: RecorderState, _ to: RecorderState) -> Bool {
    switch (from, to) {
    case (.idle, .preparing), (.preparing, .previewing), (.previewing, .recording),
         (.recording, .finalizing), (.finalizing, .playback), (.previewing, .idle),
         (.playback, .idle), (.failed, .idle), (.preparing, .idle), (_, .failed): return true
    default: return false
    }
  }

  private func transition(_ next: RecorderState) {
    precondition(Self.allows(state, next))
    state = next
    if next == .recording {
      let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
      item.button?.title = "Stop FrameCast"
      item.button?.image = NSImage(systemSymbolName: "stop.circle.fill", accessibilityDescription: "Stop recording")
      item.button?.imagePosition = .imageLeading
      item.button?.target = self
      item.button?.action = #selector(stopFromMenu)
      stopButton = item
    } else if let item = stopButton {
      NSStatusBar.system.removeStatusItem(item)
      stopButton = nil
    }
    Task { [callbacks] in try? await callbacks.onRecordingStateChanged(state: next) }
  }

  @objc private func stopFromMenu() {
    guard state == .recording, !changing else { return }
    NSApp.activate(ignoringOtherApps: true)
    NSApp.windows.first(where: { $0 is MainFlutterWindow })?.deminiaturize(nil)
    Task { _ = try? await finish() }
  }

  private func begin(_ expected: RecorderState) throws {
    guard !changing, state == expected else { throw MediaFailure("Recorder is \(state).") }
    changing = true
  }

  func start(_ config: RecordingConfiguration) async throws -> Int64 {
    try begin(.idle)
    defer { changing = false }
    transition(.preparing)
    duration = 0
    current = nil
    pendingFailure = nil
    do {
      let isCameraOnly = config.captureMode == .cameraOnly
      let frames = try await Task.detached {
        try FrameSynchronizer(layout: CanvasLayout.decode(config.layoutJson),
                              cameraOnly: isCameraOnly,
                              scriptText: config.scriptText)
      }.value
      self.frames = frames
      let texture = PreviewTexture(registry)
      guard texture.id != 0 else { throw MediaFailure("Could not register the live preview.") }
      self.texture = texture
      if !isCameraOnly {
        let screen = ScreenCaptureManager(frames)
        self.screen = screen
        try await screen.start(config)
      }
      let devices = CameraCaptureManager(frames)
      self.devices = devices
      try await Task.detached { try devices.start(config) }.value
      activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical],
                                                       reason: "FrameCast live video")
      frames.run(texture: texture) { [weak self, weak frames] event in
        Task { @MainActor in
          guard let self, let frames, self.frames === frames else { return }
          await self.receive(event)
        }
      }
      return texture.id
    } catch {
      await fail(error.localizedDescription)
      throw error
    }
  }

  private func receive(_ event: FrameSynchronizer.Event) async {
    switch event {
    case .ready:
      guard state == .preparing, let texture else { return }
      transition(.previewing)
      try? await callbacks.onPreviewReady(textureId: texture.id)
    case .level(let level, let elapsed):
      guard !sendingMeter else { return }
      sendingMeter = true
      defer { sendingMeter = false }
      if state == .recording, elapsed > duration {
        duration = elapsed
        try? await callbacks.onRecordingDurationChanged(durationMs: elapsed)
      }
      try? await callbacks.onMicrophoneLevelChanged(level: level)
    case .failure(let message), .disconnected(let message):
      if case .disconnected = event {
        Task { [callbacks] in try? await callbacks.onDeviceDisconnected(device: message) }
      }
      if changing { pendingFailure = message; return }
      await interrupt(message)
    }
  }

  private func interrupt(_ message: String) async {
    if state == .recording {
      do {
        _ = try await finish()
        try? await callbacks.onRecordingError(error: RecordingError(message: message, stage: .recording))
      } catch { /* finish reports the error */ }
    } else {
      changing = true
      await fail(message)
      changing = false
    }
  }

  func updatePreviewLayout(_ layout: CanvasLayout) async throws {
    guard state == .previewing, !changing, let frames else { throw MediaFailure("Preview unavailable.") }
    try await frames.updateLayout(layout)
  }

  func updatePreviewScript(_ scriptText: String?) async throws {
    guard state == .previewing || state == .preparing, let frames else { return }
    await frames.updateScript(scriptText)
  }

  func record() async throws {
    try begin(.previewing)
    guard let frames else { changing = false; throw MediaFailure("Preview missing.") }
    do {
      try await frames.record()
      transition(.recording)
      changing = false
      if let pendingFailure { await interrupt(pendingFailure) }
    } catch {
      await fail(error.localizedDescription)
      changing = false
      throw error
    }
  }

  private func release() async -> VideoWriter? {
    let active = frames
    frames = nil
    let writer = await active?.stop()
    texture?.unregister()
    texture = nil
    let capture = devices
    devices = nil
    await Task.detached { capture?.stop() }.value
    await screen?.stop()
    screen = nil
    if writer == nil { endActivity() }
    return writer
  }

  private func endActivity() {
    if let activity { ProcessInfo.processInfo.endActivity(activity) }
    activity = nil
  }

  private func fail(_ message: String) async {
    let stage = state
    if let writer = await release() { _ = try? await writer.finish() }
    endActivity()
    transition(.failed)
    try? await callbacks.onRecordingError(error: RecordingError(message: message, stage: stage))
  }

  func finish() async throws -> RecordingResult {
    try begin(.recording)
    defer { changing = false }
    transition(.finalizing)
    defer { endActivity() }
    do {
      guard let writer = await release() else { throw MediaFailure("Missing movie writer.") }
      let result = try await writer.finish()
      current = result
      duration = result.durationMs
      player.url = URL(fileURLWithPath: result.path)
      transition(.playback)
      try? await callbacks.onRecordingCompleted(result: result)
      return result
    } catch {
      await fail(error.localizedDescription)
      throw error
    }
  }

  func reset(previewOnly: Bool = false) async throws {
    guard !changing, state != .recording, state != .finalizing,
          !previewOnly || state == .previewing || state == .preparing else {
      throw MediaFailure("Finish the current operation first.")
    }
    changing = true
    _ = await release()
    player.clear()
    duration = 0
    if state != .idle { transition(.idle) }
    changing = false
  }

  func shutdown() async {
    while changing { try? await Task.sleep(for: .milliseconds(50)) }
    if state == .recording { _ = try? await finish() }
    try? await reset()
  }
}
