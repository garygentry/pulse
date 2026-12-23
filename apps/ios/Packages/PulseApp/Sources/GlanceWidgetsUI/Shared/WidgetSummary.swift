import Foundation
import GlanceCore
import StatusUI
import SwiftUI
import WidgetKit

/// The summary the small widget and medium's first column share: nickname, firing count, state badge and "as of".
///
/// Above the default text size it shows less so the rest can grow: the badge loses its chip and takes a short text, an
/// old "as of" loses its time, and from xxxLarge the nickname goes when there is a count. The count, the badge (symbol +
/// text) and "as of" stay at every size. Text narrower than its column needs shrinks rather than breaking inside a word.
struct WidgetSummary: View {
  let content: WidgetContent
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  private var isCompact: Bool { dynamicTypeSize > .large }

  var body: some View {
    let entry = content.entry
    VStack(alignment: .leading, spacing: 3) {
      if dynamicTypeSize < .xxxLarge || content.count == nil {
        WidgetHeader(entry: entry, showsAsOf: false)
      }
      Spacer(minLength: 0)
      if content.count != nil {
        WidgetCountText(count: content.count)
      }
      if isCompact {
        CompactStateBadge(state: entry.state, now: entry.date, isBesideCount: content.count != nil,
                          maxLines: entry.nickname == nil ? 3 : 2)
      } else {
        WidgetStateBadge(state: entry.state, now: entry.date)
      }
      AsOfLabel(fetchedAt: content.presentation.asOf, now: entry.date, isCompact: isCompact)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: content.accessibilityLabel))
  }
}

/// The state badge without its chip, for large text in a narrow column. Below a count it is one line; without a count
/// the symbol sits above the text, which may take `maxLines` lines.
private struct CompactStateBadge: View {
  let state: WidgetState
  let now: Date
  let isBesideCount: Bool
  let maxLines: Int

  var body: some View {
    let badge = WidgetStatePresentation.badge(for: state, now: now)
    let label = String(localized: WidgetStatePresentation.compactLabel(for: state, now: now))
    // A single word never gets another line: it would break between letters instead of shrinking.
    let lines = isBesideCount || !label.contains(" ") ? 1 : maxLines
    let layout = isBesideCount
      ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 4))
      : AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
    layout {
      Image(systemName: badge.symbol)
        .imageScale(.small)
        .widgetAccentable()
      Text(verbatim: label)
        .lineLimit(lines)
        // A link centres wrapped text otherwise.
        .multilineTextAlignment(.leading)
        .minimumScaleFactor(0.6)
    }
    .font(.subheadline.weight(.semibold))
    .toneStyle(badge.tone)
  }
}

/// Medium's two columns: the summary at 40% of the width, the alert rows in the rest. A `Layout`, not a
/// `GeometryReader`, so the widget still has an ideal height that a test can hold against the family's.
struct MediumColumnsLayout: Layout {
  var spacing: CGFloat = 12

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let width = proposal.replacingUnspecifiedDimensions().width
    let heights = zip(subviews, widths(in: width)).map { view, width in
      view.sizeThatFits(ProposedViewSize(width: width, height: proposal.height)).height
    }
    return CGSize(width: width, height: proposal.height ?? heights.max() ?? 0)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var x = bounds.minX
    for (view, width) in zip(subviews, widths(in: bounds.width)) {
      view.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
      x += width + spacing
    }
  }

  private func widths(in width: CGFloat) -> [CGFloat] {
    [width * 0.4, max(0, width * 0.6 - spacing)]
  }
}
