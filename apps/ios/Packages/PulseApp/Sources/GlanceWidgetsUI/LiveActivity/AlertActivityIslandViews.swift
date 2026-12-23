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
        AlertActivityIslandTitle(presentation: presentation)
          .padding(.leading, cornerInset)
      }
      DynamicIslandExpandedRegion(.trailing) {
        AlertActivityIslandChip(presentation: presentation)
          .padding(.trailing, cornerInset)
      }
      DynamicIslandExpandedRegion(.bottom) {
        AlertActivityIslandBottom(presentation: presentation, attributes: context.attributes,
                                  showsAcknowledge: ackOffered && !presentation.isStale)
          .padding(.horizontal, cornerInset)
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

  /// Keeps the expanded content clear of the Island's rounded corners, which cut it off.
  static let cornerInset: CGFloat = 6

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

/// The expanded Island's leading region: the name, and at the default size and below the target. It carries the
/// combined VoiceOver label.
///
/// The system cuts the expanded Island off at 160 points, so above the default size each region shows less, and what is
/// left out is still read by VoiceOver.
struct AlertActivityIslandTitle: View {
  let presentation: AlertActivityPresentation
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      AlertActivityName(name: presentation.name)
      if dynamicTypeSize <= .large, let target = presentation.target {
        Text(verbatim: target)
          .font(.subheadline)
          .lineLimit(1)
      }
    }
    .accessibilityElement(children: .combine)
    .accessibilityLabel(Text(presentation.accessibilityLabel))
  }
}

/// The expanded Island's trailing region: the state chip. Above the default size the state moves to the bottom region,
/// because beside the camera there is no width for it. The chip has no outline, which would take the width a long state
/// needs, and shrinks a little rather than break inside a word.
struct AlertActivityIslandChip: View {
  let presentation: AlertActivityPresentation
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    if dynamicTypeSize <= .large {
      StatusLabel(presentation.stateChip.dot)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
  }
}

/// The expanded Island's bottom region: the timer or detail line, the staleness cue and the buttons.
struct AlertActivityIslandBottom: View {
  let presentation: AlertActivityPresentation
  let attributes: AlertActivityAttributes
  let showsAcknowledge: Bool
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      if dynamicTypeSize > .large {
        stateLine
          .lineLimit(1)
          .minimumScaleFactor(0.7)
      } else {
        if let detail = presentation.detailLine {
          Text(detail)
            .font(.subheadline)
            .lineLimit(1)
        } else {
          AlertActivityTimeLine(presentation: presentation)
        }
        AlertActivityStaleLine(presentation: presentation)
      }
      AlertActivityButtons(attributes: attributes, name: presentation.name, showsAcknowledge: showsAcknowledge)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .foregroundStyle(presentation.isStale ? Tone.supportingText : Color.primary)
  }

  /// One line: the state with "Not current" while stale, else the detail line (which names the state), else the state
  /// with the timer.
  @ViewBuilder
  private var stateLine: some View {
    let chip = presentation.stateChip
    if let staleChip = presentation.staleChip {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        StatusLabel(chip.dot)
        StatusLabel(staleChip.dot)
      }
    } else if let detail = presentation.detailLine {
      StatusLabel(StatusPresentation(tone: chip.tone, label: detail, symbol: chip.symbol, variant: .dot))
    } else {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        StatusLabel(chip.dot)
          .layoutPriority(1)
        AlertActivityTimeLine(presentation: presentation)
      }
    }
  }
}
