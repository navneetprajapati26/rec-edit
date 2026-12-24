import AVKit
import FlutterMacOS
import CoreImage
import Testing
@testable import FrameCast

struct RunnerTests {
  @Test func layout() {
    let layout = VideoLayout()
    let box = layout.coreImageRect(layout.camera)
    #expect(box == CGRect(x: 1646, y: 8, width: 262, height: 262))
    let wide = CGSize(width: 1600, height: 900)
    let fit = layout.placement(wide, in: layout.screen, fill: false)
    #expect(fit.width == 1632 && fit.height == 918 && fit.midY == 540)
    let fill = layout.placement(wide, in: box, fill: true)
    #expect(fill.width > box.width && fill.height == box.height && fill.midX == box.midX)
  }

  @Test @MainActor func staticDesktopAndTextureCleanup() async throws {
    let registry = TestRegistry()
    let texture = PreviewTexture(registry)
    let frames = try FrameSynchronizer()
    var image: CVPixelBuffer?
    CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &image)
    let frame = try #require(image)
    let now = FrameSynchronizer.now
    frames.video(frame, at: now, camera: false)
    frames.run(texture: texture) { _ in }
    for _ in 0..<24 {
      let time = FrameSynchronizer.now
      frames.video(frame, at: time, camera: true)
      frames.audio(try silence(at: time), at: time)
      try await Task.sleep(for: .milliseconds(35))
    }
    _ = await frames.stop()
    #expect(registry.updates > 1)
    #expect(texture.copyPixelBuffer()?.takeRetainedValue() != nil)
    texture.unregister()
    #expect(registry.removed)
    #expect(texture.copyPixelBuffer() == nil)
    do {
      try await FrameSynchronizer().record()
      Issue.record("Recording before preview should fail")
    } catch is MediaFailure {}
  }

  @Test func timing() {
    #expect(FrameSynchronizer.index(elapsed: CMTime(value: 999, timescale: 30000)) == 0)
    #expect(FrameSynchronizer.index(elapsed: CMTime(value: 1, timescale: 30)) == 1)
    #expect(FrameSynchronizer.index(elapsed: CMTime(value: 3600, timescale: 1)) == 108000)
  }

  @Test func transitions() {
    #expect(RecordingManager.allows(.previewing, .recording))
    #expect(RecordingManager.allows(.recording, .finalizing))
    #expect(!RecordingManager.allows(.idle, .recording))
    #expect(!RecordingManager.allows(.recording, .recording))
    #expect(!RecordingManager.allows(.finalizing, .idle))
  }

  private func silence(at time: CMTime) throws -> CMSampleBuffer {
    let format = try #require(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 44100,
                                            channels: 1, interleaved: true))
    let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1470))
    pcm.frameLength = 1470
    memset(pcm.int16ChannelData![0], 0, 2940)
    var sample: CMSampleBuffer?
    var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 44100),
                                     presentationTimeStamp: time, decodeTimeStamp: .invalid)
    var size = 2
    let status = CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false,
      makeDataReadyCallback: nil, refcon: nil, formatDescription: format.formatDescription,
      sampleCount: 1470, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
      sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample)
    #expect(status == noErr)
    let result = try #require(sample)
    let copied = CMSampleBufferSetDataBufferFromAudioBufferList(result, blockBufferAllocator: nil,
      blockBufferMemoryAllocator: nil, flags: 0, bufferList: pcm.audioBufferList)
    #expect(copied == noErr)
    CMSampleBufferSetDataReady(result)
    return result
  }

  @Test func encodeAndReadBack() async throws {
    var input: CVPixelBuffer?
    CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &input)
    let image = try #require(input)
    CIContext().render(CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 180)),
                       to: image)
    let compositor = try VideoCompositor()
    let frame = try #require(try compositor.render(screen: image, camera: image))
    #expect(CVPixelBufferGetWidth(frame) == 1920 && CVPixelBufferGetHeight(frame) == 1080)
    CVPixelBufferLockBaseAddress(frame, .readOnly)
    let pixels = try #require(CVPixelBufferGetBaseAddress(frame)?.assumingMemoryBound(to: UInt8.self))
    let stride = CVPixelBufferGetBytesPerRow(frame)
    let navy = pixels[100 * stride + 1800 * 4]
    let webcam = pixels[930 * stride + 1780 * 4]
    let desktop = pixels[540 * stride + 800 * 4]
    CVPixelBufferUnlockBaseAddress(frame, .readOnly)
    #expect(navy < 60 && webcam > 230 && desktop > 230)
    let start = FrameSynchronizer.now
    let writer = try VideoWriter(start: start, directory: FileManager.default.temporaryDirectory)
    for index in 0..<30 {
      let time = start + CMTime(value: Int64(index), timescale: 30)
      try writer.append(frame, at: time)
      try writer.append(silence(at: time), at: time)
      try await Task.sleep(for: .milliseconds(33))
    }
    let movie = try await writer.finish()
    let url = URL(fileURLWithPath: movie.path)
    defer { try? FileManager.default.removeItem(at: url) }
    #expect(movie.durationMs >= 900 && movie.durationMs <= 1100)
    let asset = AVURLAsset(url: url)
    let generator = AVAssetImageGenerator(asset: asset)
    let decoded = try await generator.image(at: .zero).image
    #expect(decoded.width == 1920 && decoded.height == 1080)
    try await verifyPlayer(url)
  }

  @MainActor private func verifyPlayer(_ url: URL) async throws {
    let factory = PlayerFactory()
    factory.url = url
    let view = try #require(factory.create(withViewIdentifier: 1, arguments: nil) as? AVPlayerView)
    let player = try #require(view.player)
    for _ in 0..<60 {
      if player.currentTime().seconds > 0.02 { break }
      try await Task.sleep(for: .milliseconds(50))
    }
    #expect(player.currentItem?.status == .readyToPlay)
    #expect(player.currentTime().seconds > 0.02)
    try factory.control(.toggle)
    try factory.control(.replay)
    factory.clear()
    #expect(view.player == nil)
  }
}

private final class TestRegistry: NSObject, FlutterTextureRegistry {
  var updates = 0
  var removed = false
  func register(_ texture: FlutterTexture) -> Int64 { 42 }
  func textureFrameAvailable(_ textureId: Int64) { updates += 1 }
  func unregisterTexture(_ textureId: Int64) { removed = true }
}
