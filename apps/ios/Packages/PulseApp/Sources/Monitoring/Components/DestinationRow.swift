import SwiftUI

/// A row that pushes a Monitoring destination on the current navigation stack, styled as plain content with the
/// standard VoiceOver hint. The destination view is resolved by the section root's navigation destination.
struct DestinationRow<Label: View>: View {
  let destination: MonitoringDestination
  @ViewBuilder let label: () -> Label

  var body: some View {
    NavigationLink(value: destination) { label() }
      .buttonStyle(.plain)
      .accessibilityHint(Text(hint))
  }

  private var hint: LocalizedStringResource {
    switch destination {
    case .alert: MonitoringStrings.hintOpenAlert
    case .target: MonitoringStrings.hintOpenTarget
    }
  }
}
