import Foundation
import GlanceCore
import PulseKit
import SwiftUI
import WidgetKit

/// What the family views read from an entry, computed once per render from GlanceCore's presentation inputs.
struct WidgetContent {
  let entry: GlanceEntry
  let presentation: WidgetPresentation
  let badge: StatusPresentationValue

  init(_ entry: GlanceEntry) {
    self.entry = entry
    presentation = WidgetPresentation.make(entry.state)
    let status = WidgetStatePresentation.badge(for: entry.state, now: entry.date)
    badge = StatusPresentationValue(label: status.label, symbol: status.symbol)
  }

  /// The count to draw large: the firing count when the state has values, nil otherwise (never 0 for loading).
  var count: Int? { presentation.firingCount }

  /// The stale glyph, non-nil only for a stale state.
  var staleGlyph: String? { WidgetStatePresentation.staleGlyph(for: entry.state) }

  /// The combined VoiceOver label.
  var accessibilityLabel: String { WidgetAccessibility.label(for: entry) }

  /// The bounded alert list for a list family, or nil when the state shows no values.
  func list(family: WidgetFamily, dynamicTypeSize: DynamicTypeSize) -> WidgetAlertList? {
    guard let overview = presentation.overview else { return nil }
    let limit = WidgetListLimits.rows(for: family, dynamicTypeSize: dynamicTypeSize)
    return WidgetAlertList.rows(overview, limit: limit)
  }

  /// One line of state text for the accessory families: "{n} firing", "{n} firing · stale", or the badge text.
  var compactText: LocalizedStringResource {
    if let count {
      if staleGlyph != nil { return GlanceWidgetsStrings.firingStale(count) }
      if count > 0 { return GlanceWidgetsStrings.stateFiring(count) }
    }
    return badge.label
  }
}

/// The badge's label and symbol (the tone is applied by `WidgetStateBadge` and `ToneStyle`).
struct StatusPresentationValue {
  let label: LocalizedStringResource
  let symbol: String
}

/// The large count: rounded bold at `.largeTitle` or larger, accented, animated between values.
struct WidgetCountText: View {
  let count: Int?
  var font: Font = .system(.largeTitle, design: .rounded).bold()

  var body: some View {
    Group {
      if let count {
        Text(count, format: .number)
          .contentTransition(.numericText(value: Double(count)))
      } else {
        Text(GlanceWidgetsStrings.noCount)
      }
    }
    .font(font)
    .lineLimit(1)
    .minimumScaleFactor(0.6)
    .widgetAccentable()
  }
}

/// A `Link` when there is a URL, the plain content otherwise. The content keeps the primary text colour: a link would
/// tint it, and its supporting text with it.
struct OptionalLink<Content: View>: View {
  let destination: URL?
  @ViewBuilder let content: () -> Content

  var body: some View {
    if let destination {
      Link(destination: destination) { content().foregroundStyle(Color.primary) }
    } else {
      content()
    }
  }
}

/// The alert rows of a list family and the "+N more" line, each its own tap target.
struct WidgetAlertRows: View {
  let content: WidgetContent
  let family: WidgetFamily
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  private var rowLines: AlertRowView.Lines {
    if family == .systemLarge && dynamicTypeSize <= .large { return .one }
    if family == .systemMedium && dynamicTypeSize.isAccessibilitySize { return .three }
    return .two
  }

  var body: some View {
    if let list = content.list(family: family, dynamicTypeSize: dynamicTypeSize) {
      VStack(alignment: .leading, spacing: 4) {
        ForEach(list.rows, id: \.fingerprint) { row in
          OptionalLink(destination: WidgetTapTargets.row(row, for: content.entry)) {
            AlertRowView(row: row, lines: rowLines)
          }
        }
        if let more = WidgetListLimits.moreLine(for: list) {
          OptionalLink(destination: WidgetTapTargets.more(for: content.entry)) {
            Text(more)
              .font(.caption.weight(.semibold))
              .toneStyle(.neutral)
              .lineLimit(1)
          }
          .accessibilityElement(children: .combine)
        }
      }
    }
  }
}
