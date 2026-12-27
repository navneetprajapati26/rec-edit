import AVFoundation

// One session supplies both inputs, so camera and microphone share a clock.
final class CameraCaptureManager: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
                                  AVCaptureAudioDataOutputSampleBufferDelegate {
  private let session = AVCaptureSession()
  private let camera = AVCaptureVideoDataOutput()
  private let microphone = AVCaptureAudioDataOutput()
  private let queue = DispatchQueue(label: "FrameCast.devices", qos: .userInitiated)
  private let frames: FrameSynchronizer
  private var observers: [NSObjectProtocol] = []

  init(_ frames: FrameSynchronizer) { self.frames = frames }

  func start(_ config: RecordingConfiguration) throws {
    guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
          AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
      throw MediaFailure("Allow camera and microphone access in Media setup.")
    }
    guard let video = AVCaptureDevice(uniqueID: config.cameraId), video.hasMediaType(.video),
          let audio = AVCaptureDevice(uniqueID: config.microphoneId), audio.hasMediaType(.audio) else {
      throw MediaFailure("Camera or microphone unavailable. Refresh devices.")
    }
    for device in [video, audio] {
      let input = try AVCaptureDeviceInput(device: device)
      guard session.canAddInput(input) else { throw MediaFailure("Cannot use \(device.localizedName).") }
      session.addInput(input)
      observe(AVCaptureDevice.wasDisconnectedNotification, device, device.localizedName)
    }
    if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
    camera.alwaysDiscardsLateVideoFrames = true
    camera.setSampleBufferDelegate(self, queue: queue)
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
    for output in [camera as AVCaptureOutput, microphone] {
      guard session.canAddOutput(output) else { throw MediaFailure("Cannot attach capture output.") }
      session.addOutput(output)
    }
    let rotation = AVCaptureDevice.RotationCoordinator(device: video, previewLayer: nil)
    let angle = rotation.videoRotationAngleForHorizonLevelCapture
    if let connection = camera.connection(with: .video), connection.isVideoRotationAngleSupported(angle) {
      connection.videoRotationAngle = angle
    }
    if video.activeFormat.videoSupportedFrameRateRanges.contains(where: {
      $0.minFrameRate <= 30 && $0.maxFrameRate >= 30
    }) {
      try video.lockForConfiguration()
      defer { video.unlockForConfiguration() }
      video.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 30)
      video.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 30)
    }
    observe(AVCaptureSession.runtimeErrorNotification, session, "Camera or microphone interrupted")
    observe(AVCaptureSession.wasInterruptedNotification, session, "Capture session interrupted")
    session.startRunning()
    guard session.isRunning else { throw MediaFailure("Camera or microphone could not start.") }
  }

  private func observe(_ name: Notification.Name, _ object: AnyObject, _ message: String) {
    observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) {
      [weak frames] _ in frames?.disconnected(message)
    })
  }

  func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer,
                     from connection: AVCaptureConnection) {
    guard sample.isValid, sample.dataReadiness == .ready else { return }
    let time = FrameSynchronizer.hostTime(sample.presentationTimeStamp, session.synchronizationClock)
    if output === camera, let image = sample.imageBuffer {
      frames.video(image, at: time, camera: true)
    } else if output === microphone {
      frames.audio(sample, at: time)
    }
  }

  func stop() {
    observers.forEach { NotificationCenter.default.removeObserver($0) }
    observers.removeAll()
    camera.setSampleBufferDelegate(nil, queue: nil)
    microphone.setSampleBufferDelegate(nil, queue: nil)
    if session.isRunning { session.stopRunning() }
  }
}
