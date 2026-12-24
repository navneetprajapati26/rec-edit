import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  weak var projects: ProjectBridge?
  weak var recorder: RecordingManager?

  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard let recorder else { return super.applicationShouldTerminate(sender) }
    Task { @MainActor in
      guard await projects?.allowExit() != false else {
        sender.reply(toApplicationShouldTerminate: false)
        return
      }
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
