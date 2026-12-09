import AppShell
import SwiftUI

/// Notifications are off for Pulse in iOS Settings, so the link was not used. Opening Settings leaves the sheet up;
/// Done closes it. The guidance never requests permission again.
struct PermissionGuidance: View {
  let settingsURL: URL
  let actions: any PairingSheetActions

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        Text(NotificationsStrings.permissionTitle)
          .font(.title2.weight(.semibold))
          .accessibilityAddTraits(.isHeader)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("pairing.permission.title")
        StatusLabel(StatusPresentation(tone: .warn, label: NotificationsStrings.permissionMessage,
                                       symbol: "bell.slash", variant: .dot))
          .accessibilityIdentifier("pairing.permission.cause")
        Text(NotificationsStrings.permissionNextStep)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("pairing.permission.next")
        AdaptiveStack(horizontalAlignment: .leading, verticalAlignment: .center, spacing: 12) {
          Link(destination: settingsURL) {
            Text(NotificationsStrings.openSettings).frame(maxWidth: .infinity)
          }
          .prominentActionStyle()
          .accessibilityHint(Text(NotificationsStrings.openSettingsHint))
          .accessibilityIdentifier("pairing.permission.openSettings")
          Button { actions.finish() } label: { Text(NotificationsStrings.done).frame(maxWidth: .infinity) }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("pairing.permission.done")
        }
      }
      .padding()
      // On the content, not the ScrollView: the sheet's own identifier would replace a ScrollView's.
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("pairing.permission")
    }
  }
}
