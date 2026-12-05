import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  // A Mac app keeps running with its window closed: Rift stays in a call and
  // in the Dock, and Cmd+Q quits.
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  // Clicking Rift in the Dock (or opening it again) brings the closed window
  // back; without this a closed window could only be left by quitting.
  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag {
      mainFlutterWindow?.makeKeyAndOrderFront(nil)
    }
    return true
  }

  // A quit waits for Rift's own work (leaving the call, saving the chat)
  // without refusing it, which would stop a logout (Native/RiftQuit.h).
  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    return RiftShouldTerminate()
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
