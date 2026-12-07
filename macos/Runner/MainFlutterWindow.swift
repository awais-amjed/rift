import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    // A start on a profile another copy runs hands itself to that copy and
    // goes, before its engine starts (Native/RiftSingleInstance.h).
    if !RiftClaimSingleInstance() {
      exit(0)
    }
    // Not shown by the nib: Native/RiftLoginItem.m shows it once launching is
    // done, unless the start is to stay out of sight.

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
    // Flutter starts its engine when the window first appears, so a start
    // that stays hidden (--minimized, a hidden login start) ran no Dart: no
    // menu bar icon, no log, nothing to show the window again (Dec 1 2026).
    flutterViewController.engine.run(withEntrypoint: nil)

    super.awakeFromNib()
  }
}
