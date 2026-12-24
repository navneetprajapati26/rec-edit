import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  weak var recorder: RecordingManager?

  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard let recorder, recorder.status.state != .idle else { return super.applicationShouldTerminate(sender) }
    Task { @MainActor in
      await recorder.shutdown()
      sender.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
