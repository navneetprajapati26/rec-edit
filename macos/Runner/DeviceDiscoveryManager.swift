import AVFoundation
import ScreenCaptureKit

actor DeviceDiscoveryManager {
  private func devices(_ type: AVMediaType, _ types: [AVCaptureDevice.DeviceType]) -> [AVCaptureDevice] {
    guard AVCaptureDevice.authorizationStatus(for: type) == .authorized else { return [] }
    return AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: type, position: .unspecified)
      .devices.filter { $0.isConnected }
  }

  func cameras() -> [CameraDevice] {
    devices(.video, [.builtInWideAngleCamera, .external, .continuityCamera, .deskViewCamera])
      .map { CameraDevice(id: $0.uniqueID, name: $0.localizedName) }
  }

  func microphones() -> [MicrophoneDevice] {
    devices(.audio, [.microphone, .external])
      .map { MicrophoneDevice(id: $0.uniqueID, name: $0.localizedName) }
  }

  static func displayID(_ display: SCDisplay) -> String {
    let uuid = CGDisplayCreateUUIDFromDisplayID(display.displayID)?.takeRetainedValue()
    return uuid.map { CFUUIDCreateString(nil, $0) as String } ?? String(display.displayID)
  }

  func screenSources(verified: Bool) async throws -> ([DisplayDevice], [WindowDevice]) {
    guard verified || CGPreflightScreenCaptureAccess() else { return ([], []) }
    let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
    let displays = content.displays.map { display in
      return DisplayDevice(id: Self.displayID(display), name: "Display \(display.displayID) · \(display.width) × \(display.height)")
    }
    let windows = content.windows.compactMap { window -> WindowDevice? in
      guard let app = window.owningApplication, window.windowLayer == 0,
            app.processID != ProcessInfo.processInfo.processIdentifier else { return nil }
      let title = window.title.flatMap { $0.isEmpty ? nil : $0 } ?? "Window \(window.windowID)"
      return WindowDevice(id: String(window.windowID), name: "\(app.applicationName) · \(title)")
    }
    return (displays, windows)
  }

  func refresh(verified: Bool) async -> DeviceInventory {
    var result = DeviceInventory(cameras: cameras(), microphones: microphones(), displays: [], windows: [])
    do {
      (result.displays, result.windows) = try await screenSources(verified: verified)
    } catch {
      result.screenDiscoveryError = error.localizedDescription
    }
    return result
  }
}
