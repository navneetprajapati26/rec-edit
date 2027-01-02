import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var projects: ProjectBridge?
  private var recorderBridge: RecorderBridge?
  private var youTube: YouTubeBridge?
  private var instagram: InstagramBridge?
  private var linkedIn: LinkedInBridge?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController
    setContentSize(NSSize(width: 1240, height: 780))
    center()

    RegisterGeneratedPlugins(registry: flutterViewController)

    let messenger = flutterViewController.engine.binaryMessenger
    let registrar = flutterViewController.registrar(forPlugin: "RECeditRecorder")
    let bridge = RecorderBridge(messenger: messenger, registrar: registrar)
    (NSApp.delegate as? AppDelegate)?.recorder = bridge.recorder
    contentMinSize = NSSize(width: 940, height: 640)
    let projects = ProjectBridge(registrar.textures, messenger: messenger)
    projects.window = self
    self.projects = projects
    (NSApp.delegate as? AppDelegate)?.projects = projects
    ProjectApiSetup.setUp(binaryMessenger: messenger, api: projects)
    let youTube = YouTubeBridge(projects: projects)
    projects.youTube = youTube
    self.youTube = youTube
    YouTubeApiSetup.setUp(binaryMessenger: messenger, api: youTube)
    let instagram = InstagramBridge(projects: projects)
    projects.instagram = instagram
    self.instagram = instagram
    InstagramApiSetup.setUp(binaryMessenger: messenger, api: instagram)
    let linkedIn = LinkedInBridge(projects: projects)
    projects.linkedIn = linkedIn
    self.linkedIn = linkedIn
    LinkedInApiSetup.setUp(binaryMessenger: messenger, api: linkedIn)
    recorderBridge = bridge
    RecorderHostApiSetup.setUp(binaryMessenger: messenger, api: bridge)
    PhoneCameraApiSetup.setUp(binaryMessenger: messenger, api: bridge)

    super.awakeFromNib()
  }

  override func close() {
    Task { @MainActor in
      guard await projects?.allowExit() != false else { return }
      await recorderBridge?.recorder.shutdown()
      finishClose()
    }
  }

  private func finishClose() {
    recorderBridge?.stopTestTimer()
    if let controller = contentViewController as? FlutterViewController {
      ProjectApiSetup.setUp(binaryMessenger: controller.engine.binaryMessenger, api: nil)
      RecorderHostApiSetup.setUp(binaryMessenger: controller.engine.binaryMessenger, api: nil)
      YouTubeApiSetup.setUp(binaryMessenger: controller.engine.binaryMessenger, api: nil)
      InstagramApiSetup.setUp(binaryMessenger: controller.engine.binaryMessenger, api: nil)
      LinkedInApiSetup.setUp(binaryMessenger: controller.engine.binaryMessenger, api: nil)
    }
    recorderBridge = nil
    super.close()
  }
}
