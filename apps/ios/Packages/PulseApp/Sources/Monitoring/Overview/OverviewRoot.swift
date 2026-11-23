import AppShell
import ConnectionStore
import MonitoringCore
import PulseKit
import SwiftUI

/// The Overview section root: the estate header, the stat cards, the firing strip and the grouped host grid.
/// Reads the coordinator from the environment and needs no arguments.
public struct OverviewRoot: View {
  /// Creates the root. Requires `MonitoringCoordinator` and `ConnectionStore` in the environment.
  public init() {}

  public var body: some View {
    SessionReader { session in
      OverviewScreen(session: session)
    }
    .accessibilityIdentifier("overview.root")
    .monitoringDestinations()
  }
}

/// The Overview body for one session.
struct OverviewScreen: View {
  let session: MonitoringSession
  @Environment(MonitoringCoordinator.self) private var coordinator
  @Environment(ConnectionStore.self) private var store
  @State private var announcer = LiveAnnouncer(section: .overview)

  var body: some View {
    ViewValueGate(store: session.overview) { snapshot, receivedAt in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 20) {
          OverviewHeader(estate: snapshot.estate, generatedAt: snapshot.generatedAt, receivedAt: receivedAt,
                         clock: session.clock)
          StatHeader(stats: OverviewSummary.stats(snapshot), clock: session.clock)
          FiringStripView(snapshot: snapshot, viewIsLive: Self.isLive(store.state), clock: session.clock)
          OverviewGridView(snapshot: snapshot, server: session.server.id, preferences: coordinator.preferences)
        }
        .padding()
      }
      .refreshable { await session.overview.refresh() }
      .onChange(of: snapshot, initial: true) { _, new in
        announcer.observe(Self.observation(new))
      }
    }
    .task { session.overview.ensureStarted() }
    .onAppear {
      session.visibleSection = .overview
      announcer.isOnScreen = true
    }
    .onDisappear { announcer.isOnScreen = false }
  }

  /// The announcer input: the firing count and the worst target status.
  static func observation(_ snapshot: OverviewSnapshotV2) -> LiveAnnouncer.Observation {
    .init(firingCount: OverviewSummary.firingCount(snapshot), worst: .target(OverviewSummary.worstStatus(snapshot)))
  }

  /// Whether the connection is live, so alert evidence may count as current.
  static func isLive(_ state: ConnectionState?) -> Bool {
    if case .live = state { true } else { false }
  }
}
