import AppShell
import MonitoringCore
import PulseKit
import SwiftUI

/// The Estate section root: an Inventory / Coverage / Findings picker bound to the session's tab, the freshness row,
/// then the tab's content. Reads the coordinator from the environment and needs no arguments.
public struct EstateRoot: View {
  @Environment(MonitoringCoordinator.self) private var coordinator

  /// Creates the root. Requires `MonitoringCoordinator` and `ConnectionStore` in the environment.
  public init() {}

  public var body: some View {
    Group {
      if let session = coordinator.session {
        // A new server gives a new identity, so search expansion, sheets and scroll anchors start clean.
        EstateContent(session: session)
          .id(session.server.id)
      } else {
        StateView.loading
      }
    }
    .monitoringRouteIntents(.estate, session: coordinator.session, inbox: coordinator.inbox) { intent, session in
      RouteIntentApplication.applyEstate(intent, to: session)
    }
    .monitoringDestinations()
  }
}

/// The Estate body for one session. The tab, search and findings filter live on the session, so they survive tab
/// switches, pushes, pops and live updates, and reset with a new session.
struct EstateContent: View {
  @Bindable var session: MonitoringSession
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  /// The scroll anchor of each tab, so switching tabs returns to where the operator was.
  @State private var anchors: [EstateTab: String] = [:]

  var body: some View {
    VStack(spacing: 0) {
      Picker(selection: $session.estateTab) {
        ForEach(EstateTab.allCases, id: \.self) { tab in
          Text(MonitoringStrings.estateTab(tab)).tag(tab)
        }
      } label: {
        Text(MonitoringStrings.estateTabsLabel)
      }
      .adaptivePickerStyle(accessibilitySize: dynamicTypeSize.isAccessibilitySize)
      .padding(.horizontal)
      .padding(.vertical, 8)
      .accessibilityIdentifier("estate.tabs")

      EstateFreshnessRow(store: session.estate, clock: session.clock)

      ViewValueGate(store: session.estate) { payload, _ in
        switch session.estateTab {
        case .inventory: InventoryTab(session: session, payload: payload, anchor: anchor(.inventory))
        case .coverage: CoverageTab(session: session, payload: payload, anchor: anchor(.coverage))
        case .findings: FindingsTab(session: session, payload: payload, anchor: anchor(.findings))
        }
      }
      .frame(maxHeight: .infinity, alignment: .top)
    }
    .task { session.estate.ensureStarted() }
    .onAppear { session.visibleSection = .estate }
    // A container element, so the root's identifier does not replace the picker's and the tabs' own.
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("estate.root")
  }

  /// The scroll anchor binding for `tab`.
  private func anchor(_ tab: EstateTab) -> Binding<String?> {
    Binding(get: { anchors[tab] }, set: { anchors[tab] = $0 })
  }
}

/// "Updated …" for the estate store, plus the time-zone fallback marker when the estate's zone could not be used.
struct EstateFreshnessRow: View {
  let store: ViewStore<EstatePayload>
  let clock: EstateClock

  var body: some View {
    if case .loaded(let receivedAt) = store.phase {
      VStack(alignment: .leading, spacing: 2) {
        LastUpdatedText(since: receivedAt)
          .accessibilityIdentifier("estate.freshness")
        if clock.showsFallbackMarker {
          Text(MonitoringStrings.tzFallbackMarker)
            .font(.footnote)
            .foregroundStyle(Tone.supportingText)
            .accessibilityIdentifier("estate.tzFallback")
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal)
      .padding(.bottom, 4)
    }
  }
}

extension View {
  /// Segmented at default sizes, a menu at accessibility sizes so no label truncates.
  @ViewBuilder
  func adaptivePickerStyle(accessibilitySize: Bool) -> some View {
    if accessibilitySize {
      pickerStyle(.menu)
    } else {
      pickerStyle(.segmented)
    }
  }
}
