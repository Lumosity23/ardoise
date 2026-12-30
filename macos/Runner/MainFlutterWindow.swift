import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  /// The web pages, over and under the Flutter view.
  private var ardoise: ArdoiseWeb?

  private(set) var isClosed = false
  override func close() {
    isClosed = true
    super.close()
  }

  /// It starts with the computer: the user didn't ask to see it.
  private var startsHidden = CommandLine.arguments.contains("--arriere-plan")

  override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
    super.order(place, relativeTo: otherWin)
    guard startsHidden else { return }
    startsHidden = false
    setIsVisible(false)
    NSApp.setActivationPolicy(.accessory)
  }

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    // it was drawn under the three buttons; the tabs say what is open
    self.titleVisibility = .hidden

    RegisterGeneratedPlugins(registry: flutterViewController)
    ardoise = ArdoiseWeb(
      messenger: flutterViewController.engine.binaryMessenger, view: flutterViewController.view)

    super.awakeFromNib()
  }
}
