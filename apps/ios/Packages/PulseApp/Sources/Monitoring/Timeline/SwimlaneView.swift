import AppShell
import Foundation
import MonitoringCore
import PulseKit
import SwiftUI

/// The alert-history swimlane: one row per severity (critical, warning, info, then unknown severity when present),
/// each with up to four sub-lanes. Unmatched intervals are dashed outlines, so they differ by shape, not colour.
/// Tapping an interval (or activating its VoiceOver element) calls `open`.
struct SwimlaneView: View {
  let rows: [SeverityRow]
  let tree: LaneTree
  let window: DateInterval
  let clock: EstateClock
  let open: (SwimInterval) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ForEach(rows) { row in
        SwimlaneRowView(row: row, tree: tree, window: window, clock: clock, open: open)
      }
      if rows.contains(where: { $0.ordered.contains(where: \.unmatched) }) {
        HStack(spacing: 6) {
          RoundedRectangle(cornerRadius: 2)
            .strokeBorder(Tone.supportingText, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            .frame(width: 18, height: 10)
          Text(MonitoringStrings.swimUnmatched).font(.caption).foregroundStyle(Tone.supportingText)
        }
        .accessibilityElement(children: .combine)
      }
    }
  }
}

/// One severity row and its sub-lanes.
private struct SwimlaneRowView: View {
  let row: SeverityRow
  let tree: LaneTree
  let window: DateInterval
  let clock: EstateClock
  let open: (SwimInterval) -> Void

  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @ScaledMetric(relativeTo: .body) private var subLaneHeight: CGFloat = 12
  @ScaledMetric(relativeTo: .body) private var largeSubLaneHeight: CGFloat = 20
  @State private var width: CGFloat = 0

  private var severityKey: AlertSeverityKey { AlertSeverityKey(rawValue: row.severity.rawValue) ?? .unknown }
  private var rowStatus: TargetStatus { StatusTables.swimRow(StatusTables.alertSeverityKey(row.rowStatus)) }

  var body: some View {
    let height = dynamicTypeSize.isAccessibilitySize ? largeSubLaneHeight : subLaneHeight
    let presentation = row.ordered.isEmpty ? StatusTables.targetStatus(.known(.ok))
                                           : StatusTables.targetStatus(.known(rowStatus))
    VStack(alignment: .leading, spacing: 3) {
      AdaptiveStack {
        Text(MonitoringStrings.swimRow(row.severity)).font(.subheadline.weight(.semibold))
        StatusLabel(presentation).font(.caption)
      }
      ForEach(row.subLanes, id: \.index) { subLane in
        HStack(spacing: 6) {
          canvas(subLane)
            .frame(maxWidth: .infinity)
            .frame(height: height)
          if subLane.overflow > 0, subLane.index == row.subLanes.count - 1 {
            Text(MonitoringStrings.swimOverlapping(subLane.overflow))
              .font(.caption2)
              .foregroundStyle(Tone.supportingText)
              .accessibilityIdentifier("timeline.swimlane.overflow.\(row.severity.rawValue)")
          }
        }
      }
    }
    .padding(.horizontal)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(MonitoringStrings.swimRowLabel(String(localized: MonitoringStrings.swimRow(row.severity)),
                                                            String(localized: presentation.label))))
    .accessibilityValue(row.ordered.isEmpty ? Text(MonitoringStrings.swimNoneInWindow) : Text(verbatim: ""))
    .accessibilityChildren {
      ForEach(Array(row.ordered.enumerated()), id: \.element.identity) { index, interval in
        Rectangle()
          .accessibilityLabel(Text(verbatim: MonitoringA11y.swimIntervalText(interval, tree: tree, clock: clock)))
          .accessibilityAddTraits(.isButton)
          .accessibilityAction { open(interval) }
          .accessibilityIdentifier("timeline.swimlane.interval.\(row.severity.rawValue).\(index)")
      }
    }
    .accessibilityIdentifier("timeline.swimlane.row.\(row.severity.rawValue)")
  }

  private func canvas(_ subLane: SubLane) -> some View {
    let intervals = subLane.intervals
    let start = window.start.timeIntervalSince1970
    let span = window.duration
    let tone = StatusTables.interval(state: .known(.firing), severity: severityKey).tone
    return Canvas(rendersAsynchronously: false) { context, size in
      guard span > 0 else { return }
      for interval in intervals {
        let rect = Self.rect(interval, start: start, span: span, size: size)
        if interval.unmatched {
          context.stroke(Path(rect.insetBy(dx: 0.5, dy: 0.5)), with: .color(tone.foreground),
                         style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
        } else {
          context.fill(Path(rect), with: .color(tone.foreground))
        }
      }
    }
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    .contentShape(Rectangle())
    .onTapGesture(coordinateSpace: .local) { point in
      if let hit = Self.hit(point.x, in: intervals, start: start, span: span, width: width) { open(hit) }
    }
    .accessibilityHidden(true)
  }

  /// An interval's rectangle in a sub-lane of `size`.
  static func rect(_ interval: SwimInterval, start: Double, span: Double, size: CGSize) -> CGRect {
    let x0 = (interval.start - start) / span * size.width
    let x1 = (interval.end - start) / span * size.width
    return CGRect(x: x0, y: 0, width: max(x1 - x0, 1), height: size.height)
  }

  /// The interval under `x`, each widened to a 44 pt target; the nearest centre wins when several overlap.
  static func hit(_ x: CGFloat, in intervals: [SwimInterval], start: Double, span: Double,
                  width: CGFloat) -> SwimInterval? {
    guard span > 0, width > 0 else { return nil }
    var best: (interval: SwimInterval, distance: CGFloat)?
    for interval in intervals {
      var x0 = (interval.start - start) / span * width
      var x1 = (interval.end - start) / span * width
      if x1 - x0 < 44 {
        let mid = (x0 + x1) / 2
        x0 = mid - 22
        x1 = mid + 22
      }
      guard x >= x0, x <= x1 else { continue }
      let distance = abs((x0 + x1) / 2 - x)
      if best.map({ distance < $0.distance }) ?? true { best = (interval, distance) }
    }
    return best?.interval
  }
}
