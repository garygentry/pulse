import SwiftUI

/// The foundation's stand-in for Alerts, Estate and Timeline. It shows no monitoring data; a later feature replaces
/// each by registering its own root with `SectionRegistry`.
///
/// A `ContentUnavailableView` with the section's title and symbol and a per-section message. It also stands in for
/// any section whose registration is missing, so every `AppSection` has text. It adds no chrome: the section host
/// applies the navigation title and `.pulseChrome()` around it.
public struct SectionPlaceholderView: View {
  private let section: AppSection

  /// - Parameter section: the section this placeholder stands in for.
  public init(_ section: AppSection) {
    self.section = section
  }

  public var body: some View {
    ContentUnavailableView {
      Label { Text(section.title) } icon: { Image(systemName: section.symbol) }
    } description: {
      Text(Self.message(for: section))
    }
    .accessibilityIdentifier("placeholder.\(section.rawValue)")
  }

  /// The placeholder message for `section`.
  static func message(for section: AppSection) -> LocalizedStringResource {
    switch section {
    case .alerts: ShellStrings.placeholderAlerts
    case .estate: ShellStrings.placeholderEstate
    case .timeline: ShellStrings.placeholderTimeline
    case .overview, .settings: ShellStrings.placeholderUnavailable
    }
  }
}
