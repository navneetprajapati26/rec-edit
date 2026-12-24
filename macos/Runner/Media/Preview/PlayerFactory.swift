import AVKit
import FlutterMacOS

final class PlayerFactory: NSObject, FlutterPlatformViewFactory {
  var url: URL?
  var report: ((String) -> Void)?
  private weak var view: MovieView?

  func create(withViewIdentifier viewId: Int64, arguments args: Any?) -> NSView {
    let movie = MovieView()
    view = movie
    if let url { movie.open(url, report: report) }
    return movie
  }

  func control(_ command: PlayerCommand) throws {
    guard let url else { throw MediaFailure("No movie available.") }
    if command == .reveal {
      NSWorkspace.shared.activateFileViewerSelecting([url])
      return
    }
    guard let player = view?.player else { throw MediaFailure("Player is loading.") }
    if command == .replay || player.currentTime() >= (player.currentItem?.duration ?? .positiveInfinity) {
      player.seek(to: .zero)
      player.play()
    } else if player.timeControlStatus == .paused { player.play() }
    else { player.pause() }
  }

  func clear() {
    view?.releasePlayer()
    url = nil
  }
}

private final class MovieView: AVPlayerView {
  private var observation: NSKeyValueObservation?
  private var failure: NSObjectProtocol?

  func open(_ url: URL, report: ((String) -> Void)?) {
    controlsStyle = .floating
    showsFullScreenToggleButton = true
    videoGravity = .resizeAspect
    let item = AVPlayerItem(url: url)
    player = AVPlayer(playerItem: item)
    observation = item.observe(\.status, options: [.initial, .new]) { item, _ in
      if item.status == .failed {
        let message = item.error?.localizedDescription ?? "Unable to open recording."
        DispatchQueue.main.async { report?(message) }
      }
    }
    failure = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime,
      object: item, queue: .main) { _ in report?("Playback was interrupted.") }
    player?.play()
  }

  func releasePlayer() {
    observation?.invalidate()
    if let failure { NotificationCenter.default.removeObserver(failure) }
    failure = nil
    player?.pause()
    player = nil
  }

  deinit { releasePlayer() }
}
