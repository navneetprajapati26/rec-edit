import FlutterMacOS
import CoreVideo
import os

final class PreviewTexture: NSObject, FlutterTexture {
  private let frame = OSAllocatedUnfairLock<CVPixelBuffer?>(uncheckedState: nil)
  private let pending = OSAllocatedUnfairLock(initialState: false)
  private let registry: FlutterTextureRegistry
  private(set) var id: Int64 = -1

  init(_ registry: FlutterTextureRegistry) {
    self.registry = registry
    super.init()
    id = registry.register(self)
  }

  func publish(_ buffer: CVPixelBuffer) {
    frame.withLockUnchecked { $0 = buffer }
    let notify = pending.withLock { scheduled in
      guard !scheduled else { return false }
      scheduled = true
      return true
    }
    if notify {
      DispatchQueue.main.async { [weak self] in
        guard let self, self.id >= 0 else { return }
        self.pending.withLock { $0 = false }
        self.registry.textureFrameAvailable(self.id)
      }
    }
  }

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    frame.withLockUnchecked { $0.map { Unmanaged.passRetained($0) } }
  }

  func unregister() {
    registry.unregisterTexture(id)
    id = -1
    frame.withLockUnchecked { $0 = nil }
  }
}
