import AppShell
import PulseKit
import SwiftUI

/// The view-value layer every screen shares: the value with its receive time once one has arrived, an error for a
/// terminal first failure, and loading otherwise.
struct ViewValueGate<Value: Sendable & Equatable, Content: View>: View {
  let store: ViewStore<Value>
  @ViewBuilder let content: (Value, Date) -> Content

  var body: some View {
    if let value = store.value, case .loaded(let receivedAt) = store.phase {
      content(value, receivedAt)
    } else if store.value == nil, let failure = store.lastFailure, Self.isTerminal(failure) {
      // The first fetch failed: an error with Retry, never an endless spinner.
      StateView.error(failure)
    } else {
      StateView.loading
    }
  }

  /// `.notReady` and `.cancelled` keep the loading state; every other failure is shown as an error.
  static func isTerminal(_ error: PulseError) -> Bool {
    switch error {
    case .notReady, .cancelled: false
    default: true
    }
  }
}
