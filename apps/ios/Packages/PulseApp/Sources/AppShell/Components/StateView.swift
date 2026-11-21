import ConnectionStore
import PulseKit
import SwiftUI

/// Empty, loading, error and incompatible presentation for a section's content area.
///
/// Built on `ContentUnavailableView`, so it centres, scales with Dynamic Type and reads well in VoiceOver. Retry
/// appears for `.error` and `.incompatible` when an ancestor sets `.onStateRetry`.
public enum StateView: View {
  /// No content to show.
  case empty
  /// Content is loading.
  case loading
  /// A read failed. The text reuses the connection-state wording. `.cancelled` renders nothing.
  case error(PulseError)
  /// The active server is incompatible. Names the side to update.
  case incompatible(IncompatibleSide)

  public var body: some View { StateViewContent(kind: self) }
}

/// A retry action supplied through the environment, because an enum view cannot store one.
public struct StateRetryAction: Sendable {
  private let handler: @MainActor @Sendable () -> Void
  /// Wraps `handler`.
  public init(_ handler: @escaping @MainActor @Sendable () -> Void) { self.handler = handler }
  /// Runs the action.
  @MainActor public func callAsFunction() { handler() }
}

extension EnvironmentValues {
  /// The retry `StateView` offers. `nil` (the default) hides Retry.
  @Entry public var stateRetry: StateRetryAction? = nil
}

extension View {
  /// Supplies the retry every descendant `StateView` offers (typically `ConnectionStore`'s retry).
  public func onStateRetry(_ action: @escaping @MainActor @Sendable () -> Void) -> some View {
    environment(\.stateRetry, StateRetryAction(action))
  }
}

/// Internal rendering.
struct StateViewContent: View {
  let kind: StateView
  @Environment(\.stateRetry) private var retry

  var body: some View {
    switch kind {
    case .empty:
      ContentUnavailableView {
        Label { Text(ShellStrings.emptyTitle) } icon: { Image(systemName: "tray") }
      } description: {
        Text(ShellStrings.emptyMessage)
      }
    case .loading:
      ProgressView { Text(ShellStrings.loading) }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    case .error(let error):
      if let message = error.stateMessage { messageView(message) }
    case .incompatible(let side):
      if let message = ConnectionState.incompatible(side).message { messageView(message) }
    }
  }

  @ViewBuilder private func messageView(_ message: StateMessage) -> some View {
    ContentUnavailableView {
      Label {
        Text(message.title)
      } icon: {
        Image(systemName: message.presentation.symbol).foregroundStyle(message.presentation.tone.foreground)
      }
    } description: {
      Text(message.message)
    } actions: {
      if message.offersRetry, let retry {
        Button { retry() } label: { Text(ShellStrings.retry) }
          .buttonStyle(.bordered)
          .accessibilityHint(Text(ShellStrings.retryHint))
          .accessibilityIdentifier("stateView.retry")
      }
    }
    .accessibilityElement(children: .contain)
    // The tone is part of the identifier so UI tests can check it without reading colours.
    .accessibilityIdentifier("stateView.\(message.presentation.tone.rawValue)")
  }
}
