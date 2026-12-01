import AppShell
import Foundation
import MonitoringCore
import PulseKit
import SwiftUI

/// What a lane row represents, and whether it navigates.
enum LaneSubject: Sendable, Equatable {
  /// A host or service lane: tappable, opens target detail.
  case target(LaneNode, TargetKey)
  /// A DNS-domain check or an endpoint lane with no parent: not tappable.
  case endpoint(name: String, endpoint: String)
  /// The Domains group header (aggregate of its domains): not tappable.
  case domainsHeader(count: Int)

  /// The lane's display name.
  var name: String {
    switch self {
    case .target(let node, _): node.label
    case .endpoint(let name, _): name
    case .domainsHeader(let count): String(localized: MonitoringStrings.timelineDomains(count))
    }
  }

  /// `true` for host and service lanes, which open target detail.
  var isTarget: Bool {
    if case .target = self { true } else { false }
  }
}

/// A host's or the Domains header's expand control.
struct LaneDisclosure {
  let isExpanded: Bool
  let toggle: @MainActor () -> Void
  let identifier: String
}

/// One lane: a label column and a `LaneCanvas`. A tap on a host or service lane's label column opens target detail;
/// endpoint lanes and the Domains header never navigate. A tap on the plot places the scrub cursor and readout, and a
/// tap on the cursor (within 22 pt) removes it; VoiceOver steps segment by segment.
struct LaneRow: View {
  let subject: LaneSubject
  /// `nil` when the lane's target does not keep the selected range.
  let evidence: LaneEvidenceResult?
  let window: DateInterval
  let range: RangeID
  let clock: EstateClock
  /// The lane's status (`LaneNode.status`, or the worst segment for endpoint lanes).
  let status: TargetStatus
  /// 1 for hosts and the Domains header, 2 for services and domains.
  let level: Int
  /// A service whose checks keep no history.
  var checkHistoryUnavailable = false
  var disclosure: LaneDisclosure?
  let identifier: String
  /// Whether the lane is highlighted after a route selected it.
  var highlighted = false

  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @ScaledMetric(relativeTo: .body) private var labelWidth: CGFloat = 120
  @ScaledMetric(relativeTo: .body) private var canvasHeight: CGFloat = 20
  @ScaledMetric(relativeTo: .body) private var largeCanvasHeight: CGFloat = 32
  @State private var scrubTime: Date?
  @State private var canvasWidth: CGFloat = 0
  @State private var stepIndex: Int?

  var body: some View {
    HStack(alignment: .top, spacing: 4) {
      if let disclosure {
        Button(action: disclosure.toggle) {
          Image(systemName: disclosure.isExpanded ? "chevron.down" : "chevron.right")
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text(disclosure.isExpanded ? MonitoringStrings.inventoryHideServices
                                                       : MonitoringStrings.inventoryShowServices))
        .accessibilityIdentifier(disclosure.identifier)
      } else {
        Color.clear.frame(width: 44, height: 1).accessibilityHidden(true)
      }
      switch subject {
      case .target(_, let key):
        NavigationLink(value: MonitoringDestination.target(key)) { lane }
          .buttonStyle(.plain)
      case .endpoint, .domainsHeader:
        lane
      }
    }
    .padding(.leading, CGFloat(max(level - 1, 0)) * 16)
    .padding(.horizontal)
    .padding(.vertical, 4)
    .overlay {
      if highlighted {
        RoundedRectangle(cornerRadius: 6)
          .strokeBorder(StatusTables.alertSeverity("info").tone.border, lineWidth: 2)
      }
    }
  }

  // MARK: Lane

  private var isLarge: Bool { dynamicTypeSize.isAccessibilitySize }

  private var lane: some View {
    VStack(alignment: .leading, spacing: 2) {
      if !isLarge, let readout { readoutText(readout) }
      if isLarge {
        VStack(alignment: .leading, spacing: 4) {
          labelColumn
          plot
        }
      } else {
        HStack(alignment: .center, spacing: 8) {
          labelColumn.frame(width: labelWidth, alignment: .leading)
          plot
        }
      }
      if isLarge, let readout { readoutText(readout) }
    }
    .contentShape(Rectangle())
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: LaneAccessibility.label(subject: subject, status: status,
                                                               partial: evidence?.partial != nil)))
    .accessibilityValue(Text(verbatim: accessibilityValue))
    .accessibilityAdjustableAction { direction in step(direction) }
    .accessibilityAddTraits(subject.isTarget ? .isButton : [])
    .accessibilityHint(Text(subject.isTarget ? MonitoringStrings.opensTargetDetail : MonitoringStrings.laneAdjustHint))
    .modifier(ShowServicesAction(disclosure: disclosure))
    .accessibilityIdentifier(identifier)
    .sensoryFeedback(.selection, trigger: scrubIndex)
  }

  private var labelColumn: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(verbatim: subject.name)
        .font(level == 1 ? .subheadline.weight(.semibold) : .subheadline)
        .lineLimit(isLarge ? nil : 2)
      StatusLabel(StatusTables.targetStatus(.known(status)))
        .font(.caption)
      if let partial = evidence?.partial {
        Text(verbatim: partialText(partial))
          .font(.caption)
          .foregroundStyle(Tone.supportingText)
          .fixedSize(horizontal: false, vertical: true)
      }
      if checkHistoryUnavailable {
        Text(MonitoringStrings.timelineCheckHistoryUnavailable)
          .font(.caption)
          .foregroundStyle(Tone.supportingText)
      }
    }
  }

  @ViewBuilder
  private var plot: some View {
    if let evidence {
      LaneCanvas(segments: evidence.segments, window: window, scrub: cursor)
        .frame(maxWidth: .infinity)
        .frame(height: isLarge ? largeCanvasHeight : canvasHeight)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { canvasWidth = $0 }
        // A tap places the cursor (a tap at the cursor removes it). A drag recognizer on the plot would take
        // every vertical swipe from the scroll view, so the timeline could not be scrolled over its lanes.
        .onTapGesture(coordinateSpace: .local) { point in placeCursor(at: point.x) }
        .onChange(of: window) {
          // The live window moves every minute; keep the cursor while its time is still on the plot.
          if let scrubTime, !window.contains(scrubTime) { self.scrubTime = nil }
        }
    } else {
      Text(MonitoringStrings.timelineRangeNotAvailable)
        .font(.caption)
        .foregroundStyle(Tone.supportingText)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private func readoutText(_ text: String) -> some View {
    Text(verbatim: text)
      .font(.caption.monospacedDigit())
      .fixedSize(horizontal: false, vertical: true)
      .accessibilityIdentifier("timeline.lane.readout")
  }

  private func partialText(_ reason: PartialReason) -> String {
    let since = (evidence?.coverageSince).map { clock.format(Date(timeIntervalSince1970: $0)) }
    let partial = String(localized: MonitoringStrings.timelinePartialEvidence)
    return "\(partial) · \(String(localized: MonitoringStrings.timelinePartial(reason, since: since)))"
  }

  // MARK: Scrubbing and stepping

  /// Where the cursor is: the scrub position, else the middle of the VoiceOver step's segment.
  private var cursor: Date? {
    if let scrubTime { return scrubTime }
    guard let stepIndex, let segments = evidence?.segments, segments.indices.contains(stepIndex) else { return nil }
    let segment = segments[stepIndex]
    return Date(timeIntervalSince1970: (segment.start + segment.end) / 2)
  }

  /// The index of the segment under the scrub cursor, for the selection feedback.
  private var scrubIndex: Int? {
    guard let scrubTime, let segments = evidence?.segments else { return nil }
    let t = scrubTime.timeIntervalSince1970
    return segments.firstIndex { $0.start <= t && t < $0.end } ?? (segments.isEmpty ? nil : segments.count - 1)
  }

  private var readout: String? {
    guard let scrubTime, let segments = evidence?.segments,
          let segment = LaneEvidence.segment(at: scrubTime.timeIntervalSince1970, in: segments) else { return nil }
    return LaneAccessibility.readout(segment, at: scrubTime, clock: clock)
  }

  private var accessibilityValue: String {
    guard let evidence else { return String(localized: MonitoringStrings.timelineRangeNotAvailable) }
    if let stepIndex, evidence.segments.indices.contains(stepIndex) {
      return LaneAccessibility.stepText(evidence.segments[stepIndex], clock: clock)
    }
    return LaneAccessibility.summary(evidence, range: range, clock: clock)
  }

  /// Moves the cursor to `x`, or removes it when the tap lands on it.
  private func placeCursor(at x: CGFloat) {
    if let scrubTime, canvasWidth > 0 {
      let cursorX = CGFloat(scrubTime.timeIntervalSince(window.start) / window.duration) * canvasWidth
      if abs(cursorX - x) <= 22 {
        self.scrubTime = nil
        return
      }
    }
    scrub(to: x)
  }

  private func scrub(to x: CGFloat) {
    guard canvasWidth > 0 else { return }
    let fraction = min(max(x / canvasWidth, 0), 1)
    scrubTime = window.start.addingTimeInterval(window.duration * fraction)
    guard let readout else { return }
    LiveAnnouncer.postPolite(AttributedString(readout))
  }

  private func step(_ direction: AccessibilityAdjustmentDirection) {
    guard let segments = evidence?.segments, !segments.isEmpty else { return }
    // A VoiceOver step drives the cursor, so a tap cursor gives way to it.
    scrubTime = nil
    switch direction {
    case .increment: stepIndex = min((stepIndex ?? -1) + 1, segments.count - 1)
    case .decrement: stepIndex = max((stepIndex ?? segments.count) - 1, 0)
    @unknown default: break
    }
  }
}

/// The named "Show services" / "Hide services" action on a lane with children.
private struct ShowServicesAction: ViewModifier {
  let disclosure: LaneDisclosure?

  func body(content: Content) -> some View {
    if let disclosure {
      content.accessibilityAction(named: Text(disclosure.isExpanded ? MonitoringStrings.inventoryHideServices
                                                                   : MonitoringStrings.inventoryShowServices)) {
        disclosure.toggle()
      }
    } else {
      content
    }
  }
}
