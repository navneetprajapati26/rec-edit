import AVFoundation
import CoreGraphics
import ScreenCaptureKit
import os

final class PermissionManager {
  private let verification = OSAllocatedUnfairLock(initialState: false)

  var verifiedScreenAccess: Bool { verification.withLock { $0 } }

  var hasScreenAccess: Bool {
    CGPreflightScreenCaptureAccess() || verifiedScreenAccess
  }

  func invalidateScreenVerification() {
    verification.withLock { $0 = false }
  }

  func checkPermissions() -> RecorderPermissions {
    RecorderPermissions(camera: status(.video), microphone: status(.audio),
      screenRecording: hasScreenAccess ? .granted : .notGranted)
  }

  private func status(_ type: AVMediaType) -> PermissionStatus {
    switch AVCaptureDevice.authorizationStatus(for: type) {
    case .authorized: return .granted
    case .denied: return .denied
    case .restricted: return .restricted
    case .notDetermined: return .notDetermined
    @unknown default: return .notGranted
    }
  }

  @MainActor func request(_ kind: PermissionKind) async -> PermissionStatus {
    if kind == .screenRecording {
      // Only an explicit request may trigger ScreenCaptureKit's consent dialog.
      do {
        _ = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        verification.withLock { $0 = true }
        return .granted
      } catch {
        verification.withLock { $0 = false }
        return .notGranted
      }
    }
    let type: AVMediaType = kind == .camera ? .video : .audio
    if status(type) == .notDetermined {
      _ = await AVCaptureDevice.requestAccess(for: type)
    }
    return status(type)
  }
}
