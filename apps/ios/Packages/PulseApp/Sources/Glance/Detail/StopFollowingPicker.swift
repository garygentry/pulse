import AppShell // `closesForAppRoutes`
import Foundation
import PulseKit
import SwiftUI

/// The dialog shown while the follow limit is reached: pick a followed alert to stop following, or cancel.
///
/// Attached once per alert detail, for `fingerprint`'s own prompt only, and outside detail's lazy content
/// (`AlertDetailAccessoryProvider.sheetHost`), which would close the dialog when it unloads the row. It reads `LiveActivityController.limitPrompt` from the environment and answers
/// through `resolveLimitPrompt`.
///
/// An alert rather than a confirmation dialog: the system draws the latter as a popover pointing at the view it is
/// attached to, which has no place on screen here, and gives it no visible Cancel.
///
/// Concurrency: `@MainActor` (a SwiftUI view modifier).
struct StopFollowingPicker: ViewModifier {
  let fingerprint: String
  @Environment(LiveActivityController.self) private var controller

  func body(content: Content) -> some View {
    let prompt = controller.limitPrompt.flatMap { $0.pendingFingerprint == fingerprint ? $0 : nil }
    content.alert(
      Text(GlanceStrings.followPickerTitle),
      isPresented: Binding(
        get: { controller.limitPrompt?.pendingFingerprint == fingerprint },
        // Every way out goes through a button.
        set: { _ in }),
      presenting: prompt
    ) { prompt in
      ForEach(prompt.candidates) { entry in
        Button(role: .destructive) {
          Task { _ = await controller.resolveLimitPrompt(.replace(fingerprint: entry.fingerprint)) }
        } label: {
          Text(Self.rowTitle(entry.state))
        }
        .accessibilityIdentifier("glance.follow.picker.\(entry.fingerprint)")
      }
      Button(role: .cancel) {
        Task { _ = await controller.resolveLimitPrompt(.cancel) }
      } label: {
        Text(GlanceStrings.writeCancel)
      }
    } message: { _ in
      Text(GlanceStrings.followPickerMessage)
    }
    // A route leaves the question unanswered, which is a cancel.
    .closesForAppRoutes(isPresented: Binding(
      get: { controller.limitPrompt?.pendingFingerprint == fingerprint },
      set: { if !$0 { Task { _ = await controller.resolveLimitPrompt(.cancel) } } }))
  }

  /// "{name} · {target}", or the name alone when the alert has no target.
  static func rowTitle(_ state: AlertActivityState) -> LocalizedStringResource {
    guard let target = state.target else { return GlanceStrings.followPickerRowName(state.name) }
    return GlanceStrings.followPickerRow(name: state.name, target: target.id)
  }
}

extension View {
  /// Attaches the stop-following dialog for a follow of `fingerprint`.
  func stopFollowingPicker(for fingerprint: String) -> some View {
    modifier(StopFollowingPicker(fingerprint: fingerprint))
  }
}
