import ScreenCaptureKit

final class ScreenCaptureManager: NSObject, SCStreamOutput, SCStreamDelegate {
  private var stream: SCStream?
  private let frames: FrameSynchronizer
  private var monitor: Task<Void, Never>?

  init(_ frames: FrameSynchronizer) { self.frames = frames }

  func start(_ config: RecordingConfiguration) async throws {
    let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
    let filter: SCContentFilter
    let pid = ProcessInfo.processInfo.processIdentifier
    switch config.kind {
    case .display:
      guard let display = content.displays.first(where: { DeviceDiscoveryManager.displayID($0) == config.sourceId })
      else { throw MediaFailure("Display disconnected. Refresh devices.") }
      let own = content.applications.filter { $0.processID == pid }
      filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
    case .window:
      guard let window = content.windows.first(where: { String($0.windowID) == config.sourceId }),
            window.owningApplication?.processID != pid else { throw MediaFailure("Select an open window.") }
      filter = SCContentFilter(desktopIndependentWindow: window)
    }
    let settings = SCStreamConfiguration()
    let size = filter.contentRect.size
    guard size.width > 0, size.height > 0 else { throw MediaFailure("Empty screen source.") }
    let height = CGFloat(min(2160,max(720,config.captureHeight ?? 2160)))
    let scale = min(CGFloat(filter.pointPixelScale), height * 16 / 9 / size.width, height / size.height)
    settings.width = max(2, Int(size.width * scale))
    settings.height = max(2, Int(size.height * scale))
    settings.showsCursor = true
    settings.capturesAudio = false
    settings.preservesAspectRatio = true
    settings.pixelFormat = kCVPixelFormatType_32BGRA
    settings.minimumFrameInterval = CMTime(value: 1, timescale: 30)
    settings.queueDepth = 5
    let capture = SCStream(filter: filter, configuration: settings, delegate: self)
    try capture.addStreamOutput(self, type: .screen, sampleHandlerQueue: DispatchQueue(label: "FrameCast.screen"))
    stream = capture
    try await capture.startCapture()
    // A closed window may leave an idle stream. Include minimized windows in the check.
    monitor = Task { [weak frames] in
      while !Task.isCancelled {
        do {
          try await Task.sleep(for: .seconds(3))
          let snapshot = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
          let exists = config.kind == .display
            ? snapshot.displays.contains { DeviceDiscoveryManager.displayID($0) == config.sourceId }
            : snapshot.windows.contains { String($0.windowID) == config.sourceId }
          if !exists { frames?.disconnected("Screen source closed or disconnected"); return }
        } catch {
          if !Task.isCancelled { frames?.disconnected(error.localizedDescription) }
          return
        }
      }
    }
  }

  func stream(_ stream: SCStream, didStopWithError error: Error) {
    frames.disconnected(error.localizedDescription)
  }

  func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
    guard type == .screen, sample.isValid,
          let metadata = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
            as? [[SCStreamFrameInfo: Any]],
          let status = metadata.first?[.status] as? Int, status == SCFrameStatus.complete.rawValue,
          let image = sample.imageBuffer else { return }
    frames.video(image, at: FrameSynchronizer.hostTime(sample.presentationTimeStamp, stream.synchronizationClock),
                 camera: false)
  }

  func stop() async {
    monitor?.cancel()
    monitor = nil
    if let stream {
      try? await stream.stopCapture()
      try? stream.removeStreamOutput(self, type: .screen)
    }
    stream = nil
  }
}
