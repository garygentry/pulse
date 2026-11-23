import AppShell
import Foundation
import MonitoringCore
import PulseKit

/// VoiceOver text for timeline lanes. Pure apart from string-catalog lookups; every status word comes from
/// `StatusTables`, and every time from the estate clock.
enum LaneAccessibility {
  /// The most intervals a lane summary names before "and N more".
  static let maxListed = 10

  /// "<name>, <status>", plus ", partial evidence" when the lane's evidence is partial.
  static func label(subject: LaneSubject, status: TargetStatus, partial: Bool = false) -> String {
    let name = subject.name
    let word = statusText(status)
    return string(partial ? MonitoringStrings.laneLabelPartial(name, word) : MonitoringStrings.laneLabel(name, word))
  }

  /// The lane's problem intervals over the window: "No problems in the last <range>" when there are none, else
  /// "<status> <start> to <end>" for each, comma separated, at most `maxListed` and then "and N more". Unknown
  /// spans read "no data".
  static func summary(_ evidence: LaneEvidenceResult, range: RangeID, clock: EstateClock) -> String {
    let problems = LaneSummary.make(evidence).intervals
    guard !problems.isEmpty else {
      return string(MonitoringStrings.laneNoProblems(string(MonitoringStrings.chartRangeSpoken(range))))
    }
    var parts = problems.prefix(maxListed).map { item in
      string(MonitoringStrings.laneInterval(intervalWord(item.status), clock.format(item.interval.start),
                                            clock.format(item.interval.end)))
    }
    if problems.count > maxListed { parts.append(string(MonitoringStrings.laneAndMore(problems.count - maxListed))) }
    return parts.joined(separator: ", ")
  }

  /// The adjustable readout of one segment: "<status> from <start> to <end>", plus ": <alertnames>" when alerts
  /// fired. A no-data segment reads "no data".
  static func stepText(_ segment: LaneSegment, clock: EstateClock) -> String {
    let word = segmentWord(segment)
    let start = clock.format(Date(timeIntervalSince1970: segment.start))
    let end = clock.format(Date(timeIntervalSince1970: segment.end))
    guard !segment.alertnames.isEmpty else { return string(MonitoringStrings.laneStep(word, start, end)) }
    return string(MonitoringStrings.laneStepNames(word, start, end, segment.alertnames.joined(separator: ", ")))
  }

  /// The scrub readout at `time`: "<status>[: <alertnames>] at <time>", or "no data at <time>".
  static func readout(_ segment: LaneSegment, at time: Date, clock: EstateClock) -> String {
    var when = clock.format(time)
    if clock.showsFallbackMarker { when += " (\(EstateClock.fallbackMarker))" }
    let word = segmentWord(segment)
    guard !segment.alertnames.isEmpty, segment.cause != .noData else {
      return string(MonitoringStrings.laneReadout(word, when))
    }
    return string(MonitoringStrings.laneReadoutNames(word, segment.alertnames.joined(separator: ", "), when))
  }

  /// An endpoint lane's status: the worst segment, ranked critical > warning > unknown > suppressed > ok, where a
  /// no-data segment counts as unknown. No segments reads unknown (no evidence of health).
  static func endpointStatus(_ evidence: LaneEvidenceResult) -> TargetStatus {
    var worst: TargetStatus?
    for segment in evidence.segments {
      let status = segment.cause == .noData ? .unknown : segment.status
      if worst.map({ rank(status) > rank($0) }) ?? true { worst = status }
    }
    return worst ?? .unknown
  }

  /// critical 4 > warning 3 > unknown 2 > suppressed 1 > ok 0.
  static func rank(_ status: TargetStatus) -> Int {
    switch status {
    case .critical: 4
    case .warning: 3
    case .unknown: 2
    case .suppressed: 1
    case .ok: 0
    }
  }

  /// The status label for `status`.
  static func statusText(_ status: TargetStatus) -> String {
    string(StatusTables.targetStatus(.known(status)).label)
  }

  private static func segmentWord(_ segment: LaneSegment) -> String {
    segment.cause == .noData ? string(MonitoringStrings.timelineNoData) : statusText(segment.status)
  }

  private static func intervalWord(_ status: TargetStatus) -> String {
    status == .unknown ? string(MonitoringStrings.timelineNoData) : statusText(status)
  }

  private static func string(_ resource: LocalizedStringResource) -> String { String(localized: resource) }
}
