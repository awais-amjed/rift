import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  // A Mac app keeps running with its window closed: Rift stays in a call and
  // in the Dock, and Cmd+Q quits.
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
