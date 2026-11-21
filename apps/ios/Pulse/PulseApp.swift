import SwiftUI
import AppShell
import ConnectionStore
import Settings
#if DEBUG
import DebugSupport
#endif

/// Interim object graph: the store, the registries and the router behind the shell. The full composition root
/// (onboarding, settings, debug bootstrap) replaces it.
@MainActor
final class ShellGraph {
  let store: ConnectionStore
  let routes: RouteRegistry
  let sections: SectionRegistry
  let router: Router

  init() {
    store = ConnectionStore(transport: .httpsOnly)
    routes = RouteRegistry()
    sections = SectionRegistry()
    sections.register(.overview) { HomePlaceholderView() }
    sections.register(.settings) { SettingsRoot() }
    for section in AppSection.allCases where section != .overview && section != .settings {
      sections.register(section) { SectionPlaceholderView(section) }
    }
    router = Router(store: store, routes: routes)
  }
}

@main
struct PulseApp: App {
  @State private var graph = ShellGraph()
  @Environment(\.scenePhase) private var scenePhase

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
      RootView {
        ContentUnavailableView("Add a server", systemImage: "server.rack",
                               description: Text("Onboarding is not available in this build yet."))
      }
      .onOpenURL { url in graph.router.open(url, origin: .external) }
      .task { await graph.store.start() }
      .environment(graph.store)
      .environment(graph.router)
      .environment(\.sectionRegistry, graph.sections)
    }
    .onChange(of: scenePhase) { _, phase in
      switch phase {
      case .active: graph.store.sceneDidBecomeActive()
      case .background: graph.store.sceneDidEnterBackground()
      default: break
      }
    }
  }
}
