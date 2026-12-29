import AVFoundation
import FlutterMacOS
import AppKit

/// Microphone-only capture session for `screenOnly` recording mode and for a phone
/// camera, so no camera device or camera permission is required.
private final class MicrophoneCaptureManager: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
  private let session = AVCaptureSession()
  private let microphone = AVCaptureAudioDataOutput()
  private let queue = DispatchQueue(label: "RECedit.micOnly", qos: .userInitiated)
  private let frames: FrameSynchronizer
  private var observers: [NSObjectProtocol] = []

  init(_ frames: FrameSynchronizer) { self.frames = frames }

  func start(_ config: RecordingConfiguration) throws {
    guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
      throw MediaFailure("Allow microphone access in Media setup.")
    }
    guard let audio = AVCaptureDevice(uniqueID: config.microphoneId), audio.hasMediaType(.audio) else {
      throw MediaFailure("Microphone unavailable. Refresh devices.")
    }
    let input = try AVCaptureDeviceInput(device: audio)
    guard session.canAddInput(input) else { throw MediaFailure("Cannot use \(audio.localizedName).") }
    session.addInput(input)
    observe(AVCaptureDevice.wasDisconnectedNotification, audio, audio.localizedName)

    microphone.setSampleBufferDelegate(self, queue: queue)
    microphone.audioSettings = [
      AVFormatIDKey: kAudioFormatLinearPCM,
      AVSampleRateKey: 48000,
      AVNumberOfChannelsKey: 2,
      AVLinearPCMBitDepthKey: 16,
      AVLinearPCMIsFloatKey: false,
      AVLinearPCMIsNonInterleaved: false,
      AVLinearPCMIsBigEndianKey: false,
    ]
    guard session.canAddOutput(microphone) else { throw MediaFailure("Cannot attach microphone output.") }
    session.addOutput(microphone)

    observe(AVCaptureSession.runtimeErrorNotification, session, "Microphone interrupted")
    observe(AVCaptureSession.wasInterruptedNotification, session, "Audio capture session interrupted")
    session.startRunning()
    guard session.isRunning else { throw MediaFailure("Microphone could not start.") }
  }

  private func observe(_ name: Notification.Name, _ object: AnyObject, _ message: String) {
    observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) {
      [weak frames] _ in frames?.disconnected(message)
    })
  }

  func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer,
                     from connection: AVCaptureConnection) {
    guard output === microphone, sample.isValid, sample.dataReadiness == .ready else { return }
    let time = FrameSynchronizer.hostTime(sample.presentationTimeStamp, session.synchronizationClock)
    frames.audio(sample, at: time)
  }

  func stop() {
    observers.forEach { NotificationCenter.default.removeObserver($0) }
    observers.removeAll()
    microphone.setSampleBufferDelegate(nil, queue: nil)
    if session.isRunning { session.stopRunning() }
  }
}

// Lifecycle mutations are serialized on the main actor. The capture delegates never wait for it.
@MainActor
final class RecordingManager {
  private let callbacks: RecorderFlutterApi
  private let registry: FlutterTextureRegistry
  let player = PlayerFactory()
  private var texture: PreviewTexture?
  private var devices: CameraCaptureManager?
  private var microphoneOnly: MicrophoneCaptureManager?
  private var screen: ScreenCaptureManager?
  let phone = PhoneLink()
  private var usesPhone = false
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
      item.button?.title = "Stop RECedit"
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
      if let targetProjectId = config.projectId {
        _ = try await ProjectStorageService.shared.location(targetProjectId)
        if let targetAssetId = config.targetAssetId, UUID(uuidString: targetAssetId) == nil {
          throw MediaFailure("Invalid target asset identifier.")
        }
      }
      let isCameraOnly = config.captureMode == .cameraOnly
      let isScreenOnly = config.captureMode == .screenOnly
      let isPhone = !isScreenOnly && PhoneLink.isPhone(config.cameraId)
      let frames = try await Task.detached {
        try FrameSynchronizer(
          layout: CanvasLayout.decode(config.layoutJson),
          cameraOnly: isCameraOnly,
          screenOnly: isScreenOnly,
          cameraDelay: isPhone ? PhoneCameraSource.delay : 0,
          scriptText: config.scriptText,
          targetProjectId: config.projectId,
          targetAssetId: config.targetAssetId
        )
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
      if isPhone {
        guard phone.camera?.id == config.cameraId else {
          throw MediaFailure("The phone is not connected. Show a new code in Media setup.")
        }
        usesPhone = true
        phone.source.attach(frames)
      }
      if isScreenOnly || isPhone {
        let mic = MicrophoneCaptureManager(frames)
        self.microphoneOnly = mic
        try await Task.detached { try mic.start(config) }.value
      } else {
        let devices = CameraCaptureManager(frames)
        self.devices = devices
        try await Task.detached { try devices.start(config) }.value
      }
      activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical],
                                                       reason: "RECedit live video")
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
      if usesPhone { phone.source.lockRotation() }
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
    if usesPhone { phone.source.detach() }
    usesPhone = false
    let writer = await active?.stop()
    texture?.unregister()
    texture = nil
    let capture = devices
    devices = nil
    await Task.detached { capture?.stop() }.value
    let micCapture = microphoneOnly
    microphoneOnly = nil
    await Task.detached { micCapture?.stop() }.value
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
    await phone.disconnect()
  }
}
