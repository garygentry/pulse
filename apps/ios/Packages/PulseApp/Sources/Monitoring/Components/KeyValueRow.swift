import AppShell
import SwiftUI

/// A label and a full-length text value: horizontal at default sizes, stacked at accessibility sizes. The value is
/// never truncated, is selectable, and offers "Copy or share" through the share sheet.
struct KeyValueRow: View {
  let label: Text
  let value: String
  /// Monospaced for label keys and matchers.
  var monospaced = false
  let identifier: String

  var body: some View {
    AdaptiveStack(spacing: 8) {
      label.foregroundStyle(Tone.supportingText)
      Text(verbatim: value)
        .font(monospaced ? .body.monospaced() : .body)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    }
    .contextMenu { ShareLink(item: value) { Text(MonitoringStrings.copyOrShare) } }
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier(identifier)
  }
}

/// A label and a view-valued value (a status, a composed value), stacked like `KeyValueRow`. No copy menu, because
/// the value is not plain text.
struct KeyValueRowView<Value: View>: View {
  let label: Text
  let identifier: String
  @ViewBuilder let value: () -> Value

  var body: some View {
    AdaptiveStack(spacing: 8) {
      label.foregroundStyle(Tone.supportingText)
      value()
    }
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier(identifier)
  }
}
