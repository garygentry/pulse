import Foundation
import PulseKit
import SwiftUI

/// The dialog shown while the follow limit is reached: pick a followed alert to stop following, or cancel.
///
/// Attached once per alert detail. It reads `LiveActivityController.limitPrompt` from the environment and answers
/// through `resolveLimitPrompt`.
///
/// Concurrency: `@MainActor` (a SwiftUI view modifier).
struct StopFollowingPicker: ViewModifier {
  @Environment(LiveActivityController.self) private var controller

  func body(content: Content) -> some View {
    let prompt = controller.limitPrompt
    content.confirmationDialog(
      Text(GlanceStrings.followPickerTitle),
      isPresented: Binding(
        get: { controller.limitPrompt != nil },
        // Every way out goes through a button: tapping outside runs the Cancel button's action.
        set: { _ in }),
      titleVisibility: .visible,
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
  }

  /// "{name} · {target}", or the name alone when the alert has no target.
  static func rowTitle(_ state: AlertActivityState) -> LocalizedStringResource {
    guard let target = state.target else { return GlanceStrings.followPickerRowName(state.name) }
    return GlanceStrings.followPickerRow(name: state.name, target: target.id)
  }
}

extension View {
  /// Attaches the stop-following dialog.
  func stopFollowingPicker() -> some View {
    modifier(StopFollowingPicker())
  }
}
