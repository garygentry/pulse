import ActivityKit
import Foundation
import StatusUI
import SwiftUI
import WidgetKit

/// The Live Activity's Dynamic Island: compact (state icon, timer or state word), minimal (state icon) and expanded
/// (name and target, state chip, timer or detail line, and the same buttons as the Lock Screen banner).
public enum AlertActivityIsland {
  /// The Dynamic Island for `context`. `ackOffered` is `LiveActivityAckGate.isOffered(…)` for this render.
  public static func make(context: ActivityViewContext<AlertActivityAttributes>, ackOffered: Bool) -> DynamicIsland {
    let presentation = AlertActivityPresentation(state: context.state, isStale: context.isStale)
    let chip = presentation.stateChip
    return DynamicIsland {
      DynamicIslandExpandedRegion(.leading) {
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: presentation.name)
            .font(.headline)
            .lineLimit(2)
          if let target = presentation.target {
            Text(verbatim: target)
              .font(.subheadline)
              .lineLimit(1)
          }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(presentation.accessibilityLabel))
      }
      DynamicIslandExpandedRegion(.trailing) {
        AlertActivityChips(presentation: presentation)
      }
      DynamicIslandExpandedRegion(.bottom) {
        VStack(alignment: .leading, spacing: 6) {
          AlertActivityTimeLine(presentation: presentation)
          if let detail = presentation.detailLine {
            Text(detail)
              .font(.subheadline)
          }
          if presentation.isStale {
            Text(GlanceWidgetsStrings.liveActivityNotUpdated)
              .font(.footnote)
          }
          AlertActivityButtons(attributes: context.attributes, name: presentation.name,
                               showsAcknowledge: ackOffered && !presentation.isStale)
        }
        .foregroundStyle(presentation.isStale ? Color.secondary : Color.primary)
      }
    } compactLeading: {
      stateIcon(chip)
    } compactTrailing: {
      compactTrailing(presentation)
    } minimal: {
      stateIcon(chip)
    }
    .keylineTint(chip.tone.foreground)
  }

  /// The state chip's icon alone, in its tone, read as the chip's label.
  static func stateIcon(_ chip: StatusPresentation) -> some View {
    Image(systemName: chip.symbol)
      .foregroundStyle(chip.tone.foreground)
      .accessibilityLabel(Text(chip.label))
  }

  /// The running timer while firing and current; otherwise the "Not current" or "Resolved" word.
  @ViewBuilder
  static func compactTrailing(_ presentation: AlertActivityPresentation) -> some View {
    if presentation.isResolved {
      Text(GlanceWidgetsStrings.liveActivityChipResolved)
        .font(.caption)
        .lineLimit(1)
    } else if presentation.isStale {
      Text(GlanceWidgetsStrings.liveActivityNotCurrent)
        .font(.caption)
        .lineLimit(1)
    } else if let since = presentation.firingSince {
      Text(timerInterval: since...Date.distantFuture, countsDown: false)
        .monospacedDigit()
        .frame(maxWidth: 52)
    }
  }
}

/// The state chip, and the "Not current" chip while stale, stacked at the trailing edge.
struct AlertActivityChips: View {
  let presentation: AlertActivityPresentation

  var body: some View {
    VStack(alignment: .trailing, spacing: 4) {
      StatusLabel(presentation.stateChip)
      if let staleChip = presentation.staleChip {
        StatusLabel(staleChip)
      }
    }
  }
}
