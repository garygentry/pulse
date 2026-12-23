import ActivityKit
import AppIntents
import Foundation
import PulseKit
import StatusUI
import SwiftUI
import WidgetKit

/// The Live Activity's Lock Screen banner: name and state chip, target and severity, the firing timer, the
/// acknowledgement/silence/resolution line, and the Acknowledge (when offered) and Unfollow buttons. There is no
/// Silence control. While stale, the timer becomes a static "Since {time}", "Not current" and "Not updated" are added,
/// the Acknowledge button is hidden and the content is drawn in the supporting text colour. Where the rows do not fit
/// the banner's height, less is shown (`AlertActivityRows.Density`); VoiceOver always reads all of it.
public struct AlertActivityLockScreenView: View {
  private let context: ActivityViewContext<AlertActivityAttributes>
  private let ackOffered: Bool

  /// - Parameters:
  ///   - context: the activity's view context.
  ///   - ackOffered: `LiveActivityAckGate.isOffered(…)` for this render.
  public init(context: ActivityViewContext<AlertActivityAttributes>, ackOffered: Bool) {
    self.context = context
    self.ackOffered = ackOffered
  }

  public var body: some View {
    let presentation = AlertActivityPresentation(state: context.state, isStale: context.isStale)
    VStack(alignment: .leading, spacing: 8) {
      ViewThatFits(in: .vertical) {
        AlertActivityRows(presentation: presentation, density: .full)
        AlertActivityRows(presentation: presentation, density: .reduced)
        AlertActivityRows(presentation: presentation, density: .minimal)
      }
      .accessibilityElement(children: .combine)
      .accessibilityLabel(Text(presentation.accessibilityLabel))
      AlertActivityButtons(attributes: context.attributes, name: presentation.name,
                           showsAcknowledge: ackOffered && !presentation.isStale)
    }
    .padding()
    .foregroundStyle(presentation.isStale ? Tone.supportingText : Color.primary)
  }
}

/// Rows 1–4 of the banner, and the staleness row.
struct AlertActivityRows: View {
  /// How much the rows show. The name, the state and the staleness cue always stay.
  enum Density {
    /// Every row.
    case full
    /// Without the firing time where another line says more: the acknowledgement, silence or resolution, or staleness.
    case reduced
    /// Also without the target and severity.
    case minimal
  }

  let presentation: AlertActivityPresentation
  let density: Density
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        AlertActivityName(name: presentation.name)
        Spacer(minLength: 0)
        // Above the default size the chip's outline would leave the name too little width.
        StatusLabel(dynamicTypeSize > .large ? presentation.stateChip.dot : presentation.stateChip)
          .layoutPriority(1)
      }
      if density != .minimal {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          if let target = presentation.target {
            Text(verbatim: target)
              .font(.subheadline)
              .lineLimit(1)
          }
          StatusLabel(presentation.severity.dot)
            .layoutPriority(1)
        }
      }
      if density == .full || (presentation.detailLine == nil && !presentation.isStale) {
        AlertActivityTimeLine(presentation: presentation)
      }
      if let detail = presentation.detailLine {
        Text(detail)
          .font(.subheadline)
          .lineLimit(density == .minimal ? 1 : 2)
      }
      AlertActivityStaleLine(presentation: presentation)
    }
  }
}

/// The alert name. Above the default size it stays on one line and shrinks a little, rather than break inside a word.
struct AlertActivityName: View {
  let name: String
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    Text(verbatim: name)
      .font(.headline)
      .lineLimit(dynamicTypeSize > .large ? 1 : 2)
      .minimumScaleFactor(dynamicTypeSize > .large ? 0.7 : 1)
  }
}

/// While stale: "Not current", and at the default size and below also that nothing came in the last 15 minutes.
struct AlertActivityStaleLine: View {
  let presentation: AlertActivityPresentation
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    if let staleChip = presentation.staleChip {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        StatusLabel(staleChip.dot)
          .layoutPriority(1)
        if dynamicTypeSize <= .large {
          Text(GlanceWidgetsStrings.liveActivityNotUpdated)
            .font(.footnote)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
      }
    }
  }
}

extension StatusPresentation {
  /// The same status as a tinted symbol beside plain text, without the chip's outline.
  var dot: StatusPresentation { StatusPresentation(tone: tone, label: label, symbol: symbol, variant: .dot) }
}

/// Row 3: "Firing for" plus a running timer; a static "Since {time}" while stale; nothing once resolved.
struct AlertActivityTimeLine: View {
  let presentation: AlertActivityPresentation

  var body: some View {
    if let since = presentation.firingSince, !presentation.isResolved {
      if presentation.isStale {
        Text(GlanceWidgetsStrings.liveActivitySince(
          AlertActivityPresentation.time(since, now: Date(), calendar: .current)))
          .font(.subheadline)
      } else {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
          Text(GlanceWidgetsStrings.liveActivityFiringFor)
          Text(timerInterval: since...Date.distantFuture, countsDown: false)
            .monospacedDigit()
        }
        .font(.subheadline)
      }
    }
  }
}

/// Row 5: Acknowledge (only when offered and not stale) and Unfollow (always). Each is its own accessibility element.
/// Above the default size the icons go, so that both titles stay on one line.
struct AlertActivityButtons: View {
  let attributes: AlertActivityAttributes
  let name: String
  let showsAcknowledge: Bool
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    HStack(spacing: 8) {
      if showsAcknowledge {
        Button(intent: AcknowledgeAlertIntent(server: attributes.server, fingerprint: attributes.fingerprint)) {
          title(GlanceWidgetsStrings.liveActivityAcknowledge, symbol: LucideIcon.circleCheck.sfSymbol)
        }
        .accessibilityLabel(Text(GlanceWidgetsStrings.liveActivityAcknowledgeLabel(name)))
      }
      Button(intent: UnfollowAlertIntent(server: attributes.server, fingerprint: attributes.fingerprint)) {
        title(GlanceWidgetsStrings.liveActivityUnfollow, symbol: "bell.slash")
      }
      .accessibilityLabel(Text(GlanceWidgetsStrings.liveActivityUnfollowLabel(name)))
    }
    .font(.subheadline)
    .lineLimit(1)
    .buttonStyle(.bordered)
  }

  @ViewBuilder
  private func title(_ text: LocalizedStringResource, symbol: String) -> some View {
    if dynamicTypeSize > .large {
      Text(text)
    } else {
      Label { Text(text) } icon: { Image(systemName: symbol).accessibilityHidden(true) }
    }
  }
}
