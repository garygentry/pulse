import AppShell
import SwiftUI

/// First-run onboarding. `RootView` shows it, and only it, while `ConnectionStore.servers` is empty. It offers QR
/// scanning and manual entry and nothing else: no tab bar, no Settings, no Diagnostics.
/// Reads `OnboardingCoordinator` from the environment.
public struct OnboardingRoot: View {
  @Environment(OnboardingCoordinator.self) private var coordinator

  public init() {}

  public var body: some View {
    FlowHost(coordinator: coordinator, mode: .firstRun, onFinish: { _ in }) { flow in
      NavigationStack {
        EntryScreen(flow: flow, makeScanner: coordinator.makeScanner)
      }
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("onboarding.root")
    }
  }
}
