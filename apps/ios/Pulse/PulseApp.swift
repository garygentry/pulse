import SwiftUI
import AppShell
#if DEBUG
import DebugSupport
#endif

@main
struct PulseApp: App {
  init() {
    #if DEBUG
    // Keeps the debug flag names in the Debug binary; Release builds contain none of them.
    let flags = DebugLaunchArguments.allFlags
    let present = ProcessInfo.processInfo.arguments.filter { flags.contains($0) }
    if !present.isEmpty {
      print("Debug launch arguments present: \(present.joined(separator: " "))")
    }
    #endif
  }

  var body: some Scene {
    WindowGroup {
      RootView()
    }
  }
}
