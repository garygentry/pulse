import GlanceCore
import SwiftUI

/// The firing control's label: a symbol and one line of text, read the same way by VoiceOver.
public struct FiringControlLabel: View {
  let content: FiringControlContent

  /// A label for `content`.
  public init(content: FiringControlContent) {
    self.content = content
  }

  public var body: some View {
    let text = Self.text(for: content)
    Label {
      Text(text)
    } icon: {
      Image(systemName: Self.symbol(for: content))
    }
    .accessibilityLabel(Text(text))
  }

  /// "{n} firing", "Stale · {n}", "Unavailable" or "Set up Pulse".
  static func text(for content: FiringControlContent) -> LocalizedStringResource {
    guard content.isSetUp else { return GlanceWidgetsStrings.controlSetUp }
    switch content.value {
    case .count(let count): return GlanceWidgetsStrings.controlFiring(count)
    case .stale(let count): return GlanceWidgetsStrings.controlStale(count)
    case .unavailable: return GlanceWidgetsStrings.controlUnavailable
    }
  }

  /// bell, clock, xmark.circle or plus.circle.
  static func symbol(for content: FiringControlContent) -> String {
    guard content.isSetUp else { return "plus.circle" }
    switch content.value {
    case .count: return "bell"
    case .stale: return "clock"
    case .unavailable: return "xmark.circle"
    }
  }
}
