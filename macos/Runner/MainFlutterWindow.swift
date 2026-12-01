import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    // The command line reaches Dart's main as it does on Linux and Windows
    // (--minimized, --rift-profile=…); Dart ignores what it does not know.
    let project = FlutterDartProject()
    project.dartEntrypointArguments = Array(CommandLine.arguments.dropFirst())
    let flutterViewController = FlutterViewController(project: project)
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    // The runner's own rift/... channels (Native/RiftNative.m).
    RiftNativeRegister(flutterViewController)

    super.awakeFromNib()
  }
}
