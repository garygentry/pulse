import AppShell
import MonitoringCore
import PulseKit
import SwiftUI

/// One host in the Overview grid: a link to its target detail, then each service as its own link, in server order.
struct HostCell: View {
  let row: HostRow
  let groupIndex: Int
  let hostIndex: Int

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      NavigationLink(value: MonitoringDestination.target(TargetKey(kind: .host, id: row.host.drilldownId))) {
        VStack(alignment: .leading, spacing: 4) {
          AdaptiveStack(verticalAlignment: .center, spacing: 8) {
            Text(verbatim: row.host.name).font(.body.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            StatusLabel(StatusTables.targetStatus(.known(row.status)))
            Self.classText(row.host.collectionClass).font(.subheadline).foregroundStyle(Tone.supportingText)
            Text(Self.liveText(row.host.live)).font(.subheadline).foregroundStyle(Tone.supportingText)
          }
          if let suppressed = row.host.suppressed {
            SuppressionNote(suppressed: suppressed)
              .accessibilityIdentifier("overview.suppressed.\(groupIndex).\(hostIndex)")
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text(verbatim: MonitoringA11y.cellLabel(row.host)))
      .accessibilityHint(Text(MonitoringStrings.hintOpenTarget))
      .accessibilityAddTraits(.isButton)
      .accessibilityIdentifier("overview.host.\(groupIndex).\(hostIndex)")

      ForEach(Array(row.services.enumerated()), id: \.element.id) { si, service in
        ServiceChip(service: service)
          .accessibilityIdentifier("overview.service.\(groupIndex).\(hostIndex).\(si)")
      }
    }
    .padding(.vertical, 4)
  }

  /// The collection class as the web shows it (the raw class), or the generic host label for an unknown class.
  static func classText(_ collectionClass: OpenEnum<CollectionClass>) -> Text {
    switch collectionClass {
    case .known(let known): Text(verbatim: known.rawValue)
    case .unknown: Text(MonitoringStrings.unknownCollectionClass)
    }
  }

  /// "Live", "Not live" or "Liveness unknown".
  static func liveText(_ live: Bool?) -> LocalizedStringResource {
    switch live {
    case true?: MonitoringStrings.live
    case false?: MonitoringStrings.notLive
    case nil: MonitoringStrings.liveUnknown
    }
  }
}

/// A service under its host: name and status, linking to the service's target detail.
private struct ServiceChip: View {
  let service: ServiceRow

  var body: some View {
    NavigationLink(value: MonitoringDestination.target(TargetKey(kind: .service, id: service.id))) {
      VStack(alignment: .leading, spacing: 4) {
        AdaptiveStack(verticalAlignment: .center, spacing: 8) {
          Text(verbatim: service.service.name).fixedSize(horizontal: false, vertical: true)
          StatusLabel(StatusTables.targetStatus(.known(service.status)))
        }
        if let suppressed = service.service.suppressed {
          SuppressionNote(suppressed: suppressed)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.leading, 16)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: MonitoringA11y.serviceLabel(service.service)))
    .accessibilityHint(Text(MonitoringStrings.hintOpenTarget))
    .accessibilityAddTraits(.isButton)
  }
}

/// The suppression class and its rationale, in full.
struct SuppressionNote: View {
  let suppressed: OverviewSuppression

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Self.classText(suppressed.class).font(.footnote.weight(.semibold))
      Self.rationaleText(suppressed.rationale)
        .font(.footnote)
        .foregroundStyle(Tone.supportingText)
        .fixedSize(horizontal: false, vertical: true)
    }
    .accessibilityElement(children: .combine)
  }

  /// A known suppression class shows its raw name; an unknown one shows "Suppressed".
  static func classText(_ raw: String) -> Text {
    SuppressionClass(rawValue: raw) != nil ? Text(verbatim: raw) : Text(MonitoringStrings.unknownSuppressionClass)
  }

  /// The rationale verbatim, or the no-rationale copy when it is blank.
  static func rationaleText(_ rationale: String) -> Text {
    showsNoRationale(rationale) ? Text(MonitoringStrings.noRationale) : Text(verbatim: rationale)
  }

  /// Whether a rationale is blank, so the no-rationale copy shows instead.
  static func showsNoRationale(_ rationale: String) -> Bool {
    rationale.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }
}
