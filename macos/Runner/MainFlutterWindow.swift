import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var recorderBridge: RecorderBridge?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController
    setContentSize(NSSize(width: 1100, height: 700))
    center()

    RegisterGeneratedPlugins(registry: flutterViewController)

    let messenger = flutterViewController.engine.binaryMessenger
    let registrar = flutterViewController.registrar(forPlugin: "FrameCastRecorder")
    let bridge = RecorderBridge(messenger: messenger, registrar: registrar)
    (NSApp.delegate as? AppDelegate)?.recorder = bridge.recorder
    contentMinSize = NSSize(width: 760, height: 520)
    recorderBridge = bridge
    RecorderHostApiSetup.setUp(binaryMessenger: messenger, api: bridge)

    super.awakeFromNib()
  }

  override func close() {
    if let manager = recorderBridge?.recorder, manager.status.state != .idle {
      Task {
        await manager.shutdown()
        self.finishClose()
      }
      return
    }
    finishClose()
  }

  private func finishClose() {
    recorderBridge?.stopTestTimer()
    if let controller = contentViewController as? FlutterViewController {
      RecorderHostApiSetup.setUp(binaryMessenger: controller.engine.binaryMessenger, api: nil)
    }
    recorderBridge = nil
    super.close()
  }
}
