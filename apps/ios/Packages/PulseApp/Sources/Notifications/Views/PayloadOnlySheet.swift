import AppShell
import Foundation
import NotificationsCore
import PulseKit
import SwiftUI

/// Which payload-only label is shown.
enum PayloadOnlyLabel: Sendable, Equatable {
  /// The notification belongs to the push server, which is not live (inactive, loading, unreachable or stale), or the
  /// tap readiness hold expired.
  case serverUnreachable
  /// The notification belongs to a former push server, a server no longer saved, or push off.
  case serverNoLongerConnected
}

/// What the tap router hands to the sheet. Lives only in the coordinator's presentation state; never persisted.
struct PayloadSheetContent: Sendable, Equatable {
  let snapshot: PayloadSnapshot
  let label: PayloadOnlyLabel
  /// The attributed server's nickname when it is still saved.
  let serverName: String?
  /// Set only when a handoff to live detail is armed (the push server with a valid fingerprint). Drives the handoff
  /// note only.
  let handoffServerName: String?
}

/// The payload-only sheet. Presented through `NotificationsPresentations`, so the router's modal hold covers it.
struct PayloadOnlySheet: View {
  let content: PayloadSheetContent
  let onDone: @MainActor () -> Void
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    NavigationStack {
      ScrollView {
        PayloadOnlyView(content: content)
          .padding()
      }
      .navigationTitle(Text(NotificationsStrings.payloadNavTitle))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button { onDone() } label: { Text(NotificationsStrings.done) }
            .accessibilityIdentifier("payloadOnly.done")
        }
      }
    }
    .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
    .accessibilityIdentifier("payloadOnly.sheet")
  }
}

/// The notification's own content, from the delivered notification only. It holds no task, observer or client.
struct PayloadOnlyView: View {
  let content: PayloadSheetContent

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      StatusLabel(PayloadOnlyPresentation.label(content.label))
        .accessibilityIdentifier(PayloadOnlyPresentation.identifier(content.label))
        .debugTapDestination(PayloadOnlyPresentation.identifier(content.label))

      // Server-written text: verbatim, no Markdown, no localisation lookup.
      Text(verbatim: content.snapshot.title)
        .font(.title2.weight(.semibold))
        .accessibilityAddTraits(.isHeader)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
        .accessibilityIdentifier("payloadOnly.title")

      AdaptiveStack(spacing: 8) {
        StatusLabel(StatusTables.alertSeverity(content.snapshot.severity.rawValue))
          .accessibilityIdentifier("payloadOnly.severity")
        StatusLabel(PayloadOnlyPresentation.status(content.snapshot.status))
          .accessibilityIdentifier("payloadOnly.status")
      }

      if !content.snapshot.body.isEmpty {
        Text(verbatim: content.snapshot.body)
          .fixedSize(horizontal: false, vertical: true)
          .textSelection(.enabled)
          .accessibilityIdentifier("payloadOnly.body")
      }

      if let serverName = content.serverName {
        PayloadFactRow(label: NotificationsStrings.payloadServer, id: "payloadOnly.server") {
          Text(verbatim: serverName)
        }
      }
      PayloadFactRow(label: NotificationsStrings.payloadReceived, id: "payloadOnly.received") {
        // Device time zone and locale.
        Text(verbatim: content.snapshot.receivedAt.formatted(date: .abbreviated, time: .shortened))
      }

      if content.label == .serverUnreachable, let handoff = content.handoffServerName {
        Text(NotificationsStrings.payloadHandoff(server: handoff))
          .font(.footnote)
          .foregroundStyle(Tone.supportingText)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("payloadOnly.handoff")
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("payloadOnly.view")
  }
}

/// A label/value row stacked at accessibility sizes, read as one element (the same pattern as the Diagnostics row,
/// which is private to Diagnostics).
struct PayloadFactRow<Value: View>: View {
  let label: LocalizedStringResource
  let id: String
  @ViewBuilder let value: () -> Value

  var body: some View {
    AdaptiveStack(spacing: 8) {
      Text(label).foregroundStyle(Tone.supportingText)
      value()
    }
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier(id)
  }
}

/// Tone, icon and text for the two labels and the alert status. Never `.danger`: the sheet shows what arrived, not a
/// verdict on the alert.
enum PayloadOnlyPresentation {
  static func label(_ label: PayloadOnlyLabel) -> StatusPresentation {
    switch label {
    case .serverUnreachable:
      StatusPresentation(tone: .warn, label: NotificationsStrings.payloadLabelUnreachable,
                         symbol: "wifi.exclamationmark")
    case .serverNoLongerConnected:
      StatusPresentation(tone: .neutral, label: NotificationsStrings.payloadLabelNoLongerConnected,
                         symbol: "bell.slash")
    }
  }

  static func identifier(_ label: PayloadOnlyLabel) -> String {
    switch label {
    case .serverUnreachable: "payloadOnly.label.unreachable"
    case .serverNoLongerConnected: "payloadOnly.label.noLongerConnected"
    }
  }

  static func status(_ status: PushAlertStatus) -> StatusPresentation {
    switch status {
    case .firing:
      StatusPresentation(tone: .warn, label: NotificationsStrings.payloadFiring, symbol: "bell")
    case .resolved:
      StatusPresentation(tone: .ok, label: NotificationsStrings.payloadResolved, symbol: "checkmark.circle")
    }
  }
}
