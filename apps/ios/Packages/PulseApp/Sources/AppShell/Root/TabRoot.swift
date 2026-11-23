import ConnectionStore
import SwiftUI

extension AppSection {
  /// The tab title and navigation title: "Overview", "Alerts", "Estate", "Timeline", "Settings".
  public var title: LocalizedStringResource {
    switch self {
    case .overview: ShellStrings.sectionOverview
    case .alerts: ShellStrings.sectionAlerts
    case .estate: ShellStrings.sectionEstate
    case .timeline: ShellStrings.sectionTimeline
    case .settings: ShellStrings.sectionSettings
    }
  }

  /// The tab's SF Symbol.
  public var symbol: String {
    switch self {
    case .overview: "square.grid.2x2"
    case .alerts: "bell"
    case .estate: "server.rack"
    case .timeline: "clock.arrow.circlepath"
    case .settings: "gearshape"
    }
  }
}

/// The five-section tab shell. The selection is the router's, so routes can change the tab.
struct TabRoot: View {
  let sections: SectionRegistry?
  @Environment(Router.self) private var router

  var body: some View {
    @Bindable var router = router
    TabView(selection: $router.selectedSection) {
      ForEach(AppSection.allCases, id: \.self) { section in
        Tab(value: section) {
          SectionHost(section: section, registry: sections)
        } label: {
          Label { Text(section.title) } icon: { Image(systemName: section.symbol) }
        }
        .badge(sections?.badge(for: section) ?? 0)
        .accessibilityIdentifier("tab.\(section.rawValue)")
      }
    }
  }
}

/// One tab's content: its navigation stack, title and chrome. A monitoring section of an incompatible server shows
/// the incompatible state and never builds the registered root, so it starts no monitoring work.
struct SectionHost: View {
  let section: AppSection
  let registry: SectionRegistry?
  @Environment(ConnectionStore.self) private var store
  @Environment(Router.self) private var router

  var body: some View {
    @Bindable var router = router
    Group {
      if section.isMonitoring, case .incompatible(let side) = store.state {
        NavigationStack {
          StateView.incompatible(side)
            .sectionChrome(section)
        }
      } else {
        NavigationStack(path: $router.paths[section]) {
          root
            .sectionChrome(section)
        }
      }
    }
    .onStateRetry { [store] in store.retry() }
  }

  private var root: AnyView {
    if let view = registry?.root(for: section) { return view }
    MissingSectionLog.report(section)
    return AnyView(SectionPlaceholderView(section))
  }
}

extension View {
  /// The section's inline navigation title plus the shell chrome.
  fileprivate func sectionChrome(_ section: AppSection) -> some View {
    self
      .navigationTitle(Text(section.title))
      .navigationBarTitleDisplayMode(.inline)
      .pulseChrome()
  }
}
