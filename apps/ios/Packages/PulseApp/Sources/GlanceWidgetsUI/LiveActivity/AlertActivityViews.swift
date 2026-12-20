import ActivityKit
import AppIntents
import Foundation
import PulseKit
import StatusUI
import SwiftUI
import WidgetKit

/// The Live Activity's Lock Screen banner: name and state chip, target and severity, the firing timer, the
/// acknowledgement/silence/resolution line, and the Acknowledge (when offered) and Unfollow buttons. There is no
/// Silence control. While stale, the timer becomes a static "Since {time}", a "Not updated" line is added, the
/// Acknowledge button is hidden and the content is drawn in the secondary foreground.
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
        AlertActivityRows(presentation: presentation, showsSecondary: true)
        AlertActivityRows(presentation: presentation, showsSecondary: false)
      }
      .accessibilityElement(children: .combine)
      .accessibilityLabel(Text(presentation.accessibilityLabel))
      AlertActivityButtons(attributes: context.attributes, name: presentation.name,
                           showsAcknowledge: ackOffered && !presentation.isStale)
    }
    .padding()
    .foregroundStyle(presentation.isStale ? Color.secondary : Color.primary)
  }
}

/// Rows 1–4 of the banner. Rows 2 (target · severity) and 4 (detail line) are dropped when `showsSecondary` is false.
struct AlertActivityRows: View {
  let presentation: AlertActivityPresentation
  let showsSecondary: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(verbatim: presentation.name)
          .font(.headline)
          .lineLimit(2)
        Spacer(minLength: 0)
        StatusLabel(presentation.stateChip)
        if let staleChip = presentation.staleChip {
          StatusLabel(staleChip)
        }
      }
      if showsSecondary {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          if let target = presentation.target {
            Text(verbatim: target)
              .font(.subheadline)
              .lineLimit(1)
          }
          StatusLabel(dot(presentation.severity))
        }
      }
      AlertActivityTimeLine(presentation: presentation)
      if showsSecondary, let detail = presentation.detailLine {
        Text(detail)
          .font(.subheadline)
      }
      if presentation.isStale {
        Text(GlanceWidgetsStrings.liveActivityNotUpdated)
          .font(.footnote)
      }
    }
  }

  private func dot(_ presentation: StatusPresentation) -> StatusPresentation {
    StatusPresentation(tone: presentation.tone, label: presentation.label, symbol: presentation.symbol, variant: .dot)
  }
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
struct AlertActivityButtons: View {
  let attributes: AlertActivityAttributes
  let name: String
  let showsAcknowledge: Bool

  var body: some View {
    HStack(spacing: 8) {
      if showsAcknowledge {
        Button(intent: AcknowledgeAlertIntent(server: attributes.server, fingerprint: attributes.fingerprint)) {
          Label {
            Text(GlanceWidgetsStrings.liveActivityAcknowledge)
          } icon: {
            Image(systemName: LucideIcon.circleCheck.sfSymbol)
              .accessibilityHidden(true)
          }
        }
        .accessibilityLabel(Text(GlanceWidgetsStrings.liveActivityAcknowledgeLabel(name)))
      }
      Button(intent: UnfollowAlertIntent(server: attributes.server, fingerprint: attributes.fingerprint)) {
        Label {
          Text(GlanceWidgetsStrings.liveActivityUnfollow)
        } icon: {
          Image(systemName: "bell.slash")
            .accessibilityHidden(true)
        }
      }
      .accessibilityLabel(Text(GlanceWidgetsStrings.liveActivityUnfollowLabel(name)))
    }
    .font(.subheadline)
    .buttonStyle(.bordered)
  }
}
