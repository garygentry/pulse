import Foundation
import GlanceCore
import SwiftUI

/// Server nickname, a pin glyph when the widget is pinned to a non-active server, and "as of {time}".
struct WidgetHeader: View {
  let entry: GlanceEntry
  /// False on small, where "as of" moves to the footer.
  var showsAsOf: Bool = true

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 4) {
      if entry.isPinnedElsewhere {
        Image(systemName: "pin.fill")
          .imageScale(.small)
          .accessibilityLabel(Text(GlanceWidgetsStrings.pinned))
      }
      if let nickname = entry.nickname {
        Text(verbatim: nickname)
          .font(.caption.weight(.semibold))
          .lineLimit(1)
          .truncationMode(.tail)
      }
      Spacer(minLength: 4)
      if showsAsOf {
        AsOfLabel(fetchedAt: WidgetAccessibility.fetchedAt(entry.state), now: entry.date)
      }
    }
  }
}
