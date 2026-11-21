import ConnectionStore
import SwiftUI

/// One saved server: nickname, address, a status, the time of its last check, and a checkmark when active. Shared by
/// `ServerSwitcher` and Settings' server list. Display only: the caller supplies the tap action and context menus.
public struct ServerRow: View {
  private let server: SavedServer
  private let isActive: Bool
  private let status: StatusPresentation
  private let isBusy: Bool
  @ScaledMetric(relativeTo: .body) private var spacing: CGFloat = 4

  /// - Parameters:
  ///   - server: the saved server. When `server.lastHandshake` is set, its time is shown as "Checked <relative time>".
  ///   - isActive: shows the checkmark and the `.isSelected` trait.
  ///   - status: what `ServerListStatus.presentation(for:activeID:activeState:)` returns for this server.
  ///   - isBusy: shows a progress indicator in place of the checkmark while a switch to this server runs.
  public init(server: SavedServer, isActive: Bool, status: StatusPresentation, isBusy: Bool = false) {
    self.server = server
    self.isActive = isActive
    self.status = status
    self.isBusy = isBusy
  }

  public var body: some View {
    HStack(alignment: .center, spacing: spacing * 3) {
      VStack(alignment: .leading, spacing: spacing) {
        Text(server.nickname)
          .font(.body.weight(.semibold))
          .foregroundStyle(.primary)
          .fixedSize(horizontal: false, vertical: true)
        Text(server.baseURL.absoluteString)
          .font(.subheadline)
          .foregroundStyle(Tone.supportingText)
          .fixedSize(horizontal: false, vertical: true)
        AdaptiveStack(spacing: spacing * 2) {
          StatusLabel(status)
          if let checked {
            Text(checked)
              .font(.footnote)
              .foregroundStyle(Tone.supportingText)
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      trailing
    }
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
    .accessibilityLabel(accessibilityLabel)
    .accessibilityValue(accessibilityValue)
    .accessibilityAddTraits(isActive ? .isSelected : [])
    .accessibilityIdentifier("server.row.\(server.id)")
  }

  @ViewBuilder private var trailing: some View {
    if isBusy {
      ProgressView()
    } else if isActive {
      Image(systemName: "checkmark")
        .font(.body.weight(.semibold))
        .foregroundStyle(.tint)
        .accessibilityHidden(true)
    }
  }

  private var checked: LocalizedStringResource? {
    guard let at = server.lastHandshake?.at else { return nil }
    return ShellStrings.serverChecked(time: Self.relative(at))
  }

  /// "5 minutes ago", "yesterday" and so on.
  nonisolated static func relative(_ date: Date) -> String {
    date.formatted(.relative(presentation: .named))
  }

  private var accessibilityLabel: Text {
    var parts = [server.nickname, server.baseURL.absoluteString, String(localized: status.label)]
    if let checked { parts.append(String(localized: checked)) }
    return Text(parts.joined(separator: ", "))
  }

  private var accessibilityValue: Text {
    if isBusy { return Text(ShellStrings.switcherSwitching) }
    if isActive { return Text(ShellStrings.switcherRowActive) }
    return Text(verbatim: "")
  }
}
