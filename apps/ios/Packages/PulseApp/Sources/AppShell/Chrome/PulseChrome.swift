import ConnectionStore
import SwiftUI

extension View {
  /// The shell chrome for a top-level screen:
  /// - the active server's nickname and a `StatusLabel` for its connection state, as one button that opens the
  ///   server switcher;
  /// - a `ConnectionBanner` under the navigation bar (stale with age, unreachable, certificate, unhealthy,
  ///   incompatible).
  ///
  /// The section host applies it to every section root, so feature roots get it without calling it. Pushed screens
  /// may call it too. Must be inside a `NavigationStack`; reads `ConnectionStore` and `Router` from the environment.
  public func pulseChrome() -> some View {
    modifier(PulseChromeModifier())
  }
}

/// Chooses between the principal layout (nickname and status in the navigation bar) and the strip layout (the same
/// content as a full-width row under the bar) when the bar is too short: landscape, or an accessibility text size.
struct PulseChromeModifier: ViewModifier {
  @Environment(ConnectionStore.self) private var store
  @Environment(Router.self) private var router
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Environment(\.verticalSizeClass) private var verticalSizeClass

  /// The layout for a size class and text size.
  static func usesStrip(verticalSizeClass: UserInterfaceSizeClass?, dynamicTypeSize: DynamicTypeSize) -> Bool {
    verticalSizeClass == .compact || dynamicTypeSize.isAccessibilitySize
  }

  func body(content: Content) -> some View {
    let strip = Self.usesStrip(verticalSizeClass: verticalSizeClass, dynamicTypeSize: dynamicTypeSize)
    content
      .toolbar {
        if strip {
          ToolbarItem(placement: .topBarTrailing) {
            Button(action: openSwitcher) {
              Label { Text(ShellStrings.chromeSwitcherButton) } icon: { Image(systemName: "arrow.left.arrow.right") }
            }
            .accessibilityIdentifier("chrome.switcherButton")
          }
        } else {
          ToolbarItem(placement: .principal) {
            Button(action: openSwitcher) {
              VStack(spacing: 2) {
                Text(nickname)
                  .font(.subheadline.weight(.semibold))
                  .foregroundStyle(.primary)
                  .lineLimit(1)
                if let state = store.state {
                  StatusLabel(state.presentation)
                }
              }
            }
            .buttonStyle(.plain)
            .chromeServerAccessibility(label: accessibilityLabel)
          }
        }
      }
      .safeAreaInset(edge: .top, spacing: 0) {
        VStack(spacing: 0) {
          if strip {
            ChromeStrip(nickname: nickname, presentation: store.state?.presentation,
                        accessibilityLabel: accessibilityLabel, action: openSwitcher)
          }
          if let state = store.state {
            ConnectionBanner(state: state, onRetry: { [store] in store.retry() })
          }
        }
      }
  }

  private var nickname: String {
    store.active?.nickname ?? String(localized: ShellStrings.chromeNoServer)
  }

  private var accessibilityLabel: Text {
    guard let state = store.state else { return Text(nickname) }
    return Text(ShellStrings.chromeServerA11yLabel(nickname: nickname,
                                                   state: String(localized: state.presentation.label)))
  }

  private func openSwitcher() {
    router.isSwitcherPresented = true
  }
}

/// The strip layout's server button: nickname and status side by side, stacked at accessibility sizes, never
/// truncated.
struct ChromeStrip: View {
  let nickname: String
  let presentation: StatusPresentation?
  let accessibilityLabel: Text
  let action: () -> Void
  @ScaledMetric(relativeTo: .subheadline) private var padding: CGFloat = 8

  var body: some View {
    Button(action: action) {
      AdaptiveStack(verticalAlignment: .center, spacing: padding) {
        Text(nickname)
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(.primary)
          .multilineTextAlignment(.leading)
          .fixedSize(horizontal: false, vertical: true)
        if let presentation {
          StatusLabel(presentation)
        }
      }
      .padding(.horizontal)
      .padding(.vertical, padding)
      .frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .background(.bar)
    .chromeServerAccessibility(label: accessibilityLabel)
  }
}

extension View {
  /// One button element: "Active server: <nickname>. <state>.", with the switcher hint.
  fileprivate func chromeServerAccessibility(label: Text) -> some View {
    self
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(label)
      .accessibilityHint(Text(ShellStrings.chromeServerA11yHint))
      .accessibilityAddTraits(.isButton)
      .accessibilityIdentifier("chrome.server")
  }
}
