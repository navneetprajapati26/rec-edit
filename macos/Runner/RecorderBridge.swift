import AppKit
import FlutterMacOS
import SystemConfiguration

final class RecorderBridge: RecorderHostApi {
  private let callbacks: RecorderFlutterApi
  private var timerTask: Task<Void, Never>?

  let recorder: RecordingManager

  @MainActor init(messenger: FlutterBinaryMessenger, registrar: FlutterPluginRegistrar) {
    callbacks = RecorderFlutterApi(binaryMessenger: messenger)
    recorder = RecordingManager(callbacks, registrar.textures)
    registrar.register(recorder.player, withId: "framecast/player")
  }

  func startPreview(configuration: RecordingConfiguration) async throws -> Int64 {
    try await recorder.start(configuration)
  }
  func updatePreviewLayout(layoutJson: String) async throws {
    try await recorder.updatePreviewLayout(CanvasLayout.decode(layoutJson))
  }
  func updatePreviewScript(scriptText: String?) async throws {
    try await recorder.updatePreviewScript(scriptText)
  }
  func stopPreview() async throws { try await recorder.reset(previewOnly: true) }
  func startRecording() async throws { try await recorder.record() }
  func stopRecording() async throws -> RecordingResult { try await recorder.finish() }
  func getRecordingStatus() async -> RecordingStatus { await recorder.status }
  func getCurrentRecording() async -> RecordingResult? { await recorder.current }
  func disposeRecorder() async throws { try await recorder.reset() }
  func controlPlayer(command: PlayerCommand) async throws { try await recorder.player.control(command) }

  private let permissions = PermissionManager()
  private let discovery = DeviceDiscoveryManager()

  func checkPermissions() -> RecorderPermissions { permissions.checkPermissions() }
  func requestPermission(kind: PermissionKind) async -> PermissionStatus { await permissions.request(kind) }
  func getCameras() async -> [CameraDevice] { await discovery.cameras() }
  func getMicrophones() async -> [MicrophoneDevice] { await discovery.microphones() }
  func getDisplays() async throws -> [DisplayDevice] { try await discovery.screenSources(verified: permissions.verifiedScreenAccess).0 }
  func getWindows() async throws -> [WindowDevice] { try await discovery.screenSources(verified: permissions.verifiedScreenAccess).1 }
  func refreshDevices() async -> DeviceInventory {
    let result = await discovery.refresh(verified: permissions.verifiedScreenAccess)
    if result.screenDiscoveryError != nil { permissions.invalidateScreenVerification() }
    return result
  }

  func getSystemInformation() -> SystemInformation {
    var supportsARM64: Int32 = 0
    var size = MemoryLayout.size(ofValue: supportsARM64)
    let result = sysctlbyname("hw.optional.arm64", &supportsARM64, &size, nil, 0)
    let architecture = result == 0 && supportsARM64 == 1 ? "arm64" : "x86_64"
    return SystemInformation(
      macOSVersion: ProcessInfo.processInfo.operatingSystemVersionString,
      deviceName: SCDynamicStoreCopyComputerName(nil, nil) as String? ?? ProcessInfo.processInfo.hostName,
      processorArchitecture: architecture,
      availableDisplayCount: Int64(NSScreen.screens.count))
  }

  func getNativeVersion() -> String {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown"
  }

  func startTestTimer() {
    stopTestTimer()
    timerTask = Task { @MainActor [callbacks] in
      var tick: Int64 = 0
      let clock = ContinuousClock()
      var deadline = clock.now
      do {
        while !Task.isCancelled {
          deadline = deadline.advanced(by: .seconds(1))
          try await clock.sleep(until: deadline)
          try Task.checkCancellation()
          tick += 1
          try await callbacks.onTimerTick(tick: tick)
          // Skip missed intervals after sleep or a stalled Flutter engine.
          if deadline < clock.now.advanced(by: .seconds(-1)) { deadline = clock.now }
        }
      } catch {
        if !Task.isCancelled {
          let message = "Timer stopped: " + error.localizedDescription
          NSLog("%@", message)
          try? await callbacks.onNativeError(message: message)
        }
      }
    }
  }

  func stopTestTimer() {
    timerTask?.cancel()
    timerTask = nil
  }

  deinit { timerTask?.cancel() }
}
