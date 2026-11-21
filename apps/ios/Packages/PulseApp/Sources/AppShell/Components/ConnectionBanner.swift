import ConnectionStore
import SwiftUI

/// The connection-state banner the chrome shows under the navigation bar.
///
/// It renders for stale (with the age), unreachable, certificate not trusted, server unhealthy and incompatible.
/// For `.live` and `.loading` it renders nothing; the chrome `StatusLabel` already says "Connecting" or "Server is
/// starting". Placement is the chrome's concern. There is never a control that bypasses a certificate failure.
public struct ConnectionBanner: View {
  private let state: ConnectionState
  private let onRetry: (@MainActor () -> Void)?

  /// - Parameters:
  ///   - state: the active server's state.
  ///   - onRetry: the operator retry. The chrome passes `ConnectionStore.retry()`. With `nil`, no Retry button is
  ///     shown.
  public init(state: ConnectionState, onRetry: (@MainActor () -> Void)? = nil) {
    self.state = state
    self.onRetry = onRetry
  }

  public var body: some View {
    if case .loading = state {
      EmptyView()
    } else if let message = state.message {
      BannerContent(message: message, lastHeard: state.lastHeard, onRetry: message.offersRetry ? onRetry : nil)
    }
  }
}

/// Internal layout of a banner. Reading order: title, message, age, then Retry as its own element.
struct BannerContent: View {
  let message: StateMessage
  let lastHeard: Date?
  let onRetry: (@MainActor () -> Void)?
  @ScaledMetric(relativeTo: .body) private var padding: CGFloat = 12

  var body: some View {
    let tone = message.presentation.tone
    AdaptiveStack(verticalAlignment: .center, spacing: padding) {
      HStack(alignment: .firstTextBaseline, spacing: padding / 2) {
        Image(systemName: message.presentation.symbol)
          .foregroundStyle(tone.foreground)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 2) {
          Text(message.title).font(.subheadline.weight(.semibold)).foregroundStyle(tone.foreground)
          Text(message.message).font(.footnote).foregroundStyle(.primary)
          if message.kind == .stale, let lastHeard { LastUpdatedText(since: lastHeard) }
        }
        .fixedSize(horizontal: false, vertical: true)
      }
      .accessibilityElement(children: .combine)
      // The tone is part of the identifier so UI tests can check it without reading colours.
      .accessibilityIdentifier("chrome.banner.\(tone.rawValue)")
      if let onRetry {
        Button(action: onRetry) { Text(ShellStrings.retry) }
          .buttonStyle(.bordered)
          .accessibilityHint(Text(ShellStrings.retryHint))
          .accessibilityIdentifier("chrome.retry")
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(padding)
    .background(tone.background)
    .overlay(alignment: .bottom) { Rectangle().fill(tone.border).frame(height: 1) }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("chrome.banner")
    .onChange(of: message.kind, initial: true) { _, _ in
      AccessibilityNotification.Announcement(String(localized: message.title)).post()
    }
  }
}
