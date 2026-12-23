import AppShell // `AdaptiveStack`
import ConnectionStore
import Foundation
import PulseKit
import StatusUI
import SwiftUI

/// Alert detail's Follow control: starts, shows and stops the alert's Live Activity.
///
/// Reads the `LiveActivityController` from the environment and renders by its `availability`: Follow, Following
/// with Unfollow, a disabled "Starting…" while a flow runs, a disabled Follow when Live Activities are off in
/// Settings, and nothing otherwise. The last follow failure shows below with Retry.
///
/// Concurrency: `@MainActor` (a SwiftUI view).
struct FollowButton: View {
  let alert: ActiveAlert
  let silences: [ActiveSilence]
  let server: ServerID
  /// The server's nickname, for failure copy; nil renders "the server".
  var serverName: String?

  @Environment(LiveActivityController.self) private var controller

  var body: some View {
    // `follows` is observed; availability also depends on it through the tracked activities.
    _ = controller.follows
    let availability = controller.availability(for: alert, on: server)
    return VStack(alignment: .leading, spacing: 8) {
      switch availability {
      case .available:
        followButton(disabled: false)
      case .following:
        AdaptiveStack(spacing: 12) {
          Label { Text(GlanceStrings.followFollowing) } icon: { Image(systemName: "bell.fill") }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("glance.following")
          // Not the destructive role: its red is below AA on the bordered button's grey.
          Button {
            Task { await controller.unfollow(fingerprint: alert.fingerprint, on: server) }
          } label: {
            Text(GlanceStrings.followUnfollow)
          }
          .buttonStyle(.bordered)
          .accessibilityIdentifier("glance.unfollow")
        }
      case .inProgress:
        Button {} label: {
          HStack(spacing: 8) {
            ProgressView()
            Text(GlanceStrings.followStarting)
          }
        }
        .buttonStyle(.bordered)
        .disabled(true)
        .accessibilityLabel(Text(GlanceStrings.followStarting))
        .accessibilityIdentifier("glance.follow")
      case .activitiesDisabled:
        followButton(disabled: true)
        Text(GlanceStrings.followFailure(.activitiesDisabled, server: serverName))
          .font(.footnote)
          .foregroundStyle(Tone.supportingText)
      case .notPushServer, .unsupported, .alertNotActive:
        EmptyView()
      }
      if let failure = controller.failures[alert.fingerprint], availability != .following {
        HStack(spacing: 12) {
          StatusLabel(StatusPresentation(tone: .danger,
                                         label: GlanceStrings.followFailure(failure, server: serverName),
                                         symbol: "exclamationmark.triangle"))
          Button { startFollow() } label: { Text(GlanceStrings.writeRetry) }
            .buttonStyle(.bordered)
            .disabled(availability == .inProgress)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("glance.follow.failure")
      }
    }
  }

  private func followButton(disabled: Bool) -> some View {
    Button { startFollow() } label: {
      Label { Text(GlanceStrings.followButton) } icon: { Image(systemName: "bell") }
    }
    .buttonStyle(.bordered)
    .disabled(disabled)
    .accessibilityIdentifier("glance.follow")
  }

  private func startFollow() {
    Task { _ = await controller.follow(alert, silences: silences, on: server) }
  }
}
