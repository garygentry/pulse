import Foundation
import PulseKit

/// Why a segment has its status.
public enum SegmentCause: String, Sendable { case ok, alert, check, noData = "no-data", suppressed }

/// One lane segment, epoch seconds, half-open `[start, end)`.
public struct LaneSegment: Sendable, Equatable {
  public let start: Double
  public let end: Double
  public let status: TargetStatus
  public let cause: SegmentCause
  /// Distinct alert names firing (including info), code-unit sorted.
  public let alertnames: [String]
}

/// Why a lane carries the partial-evidence marker.
public enum PartialReason: String, Sendable {
  case notLoaded = "not-loaded", loading, evidenceUnavailable = "evidence-unavailable"
  case coverageLimited = "coverage-limited"
}

/// One endpoint's check evidence for a lane.
public enum CheckEvidence: Sendable, Equatable {
  case notLoaded(endpoint: String), loading(endpoint: String), unavailable(endpoint: String), error(endpoint: String)
  case ready(endpoint: String, payload: EndpointHistoryPayload)
}

/// Inputs for one lane's segments.
public struct LaneEvidenceInput: Sendable, Equatable {
  public var window: ClosedRange<Double>
  /// `nil` = alerts not loaded (whole window no data).
  public var alerts: [AlertHistoryLane]?
  public var checks: [CheckEvidence]
  public var checksNotLoaded: Bool
  /// `nil` = no-data source not ready (whole window no data).
  public var noData: [ClosedRange<Double>]?
  public var preCoverageIsNoData: Bool
  public var suppressed: Bool

  public init(window: ClosedRange<Double>, alerts: [AlertHistoryLane]?, checks: [CheckEvidence],
              checksNotLoaded: Bool, noData: [ClosedRange<Double>]?, preCoverageIsNoData: Bool, suppressed: Bool) {
    self.window = window
    self.alerts = alerts
    self.checks = checks
    self.checksNotLoaded = checksNotLoaded
    self.noData = noData
    self.preCoverageIsNoData = preCoverageIsNoData
    self.suppressed = suppressed
  }
}

/// One lane's derived segments.
public struct LaneEvidenceResult: Sendable, Equatable {
  /// Ordered, contiguous, covering the window exactly; adjacent equal segments coalesced.
  public let segments: [LaneSegment]
  public let partial: PartialReason?
  /// For `.coverageLimited`: epoch seconds the check coverage starts; else `nil`.
  public let coverageSince: Double?
}

/// Lane status derivation from alert history, check history and the coverage probe.
public enum LaneEvidence {
  /// A check-result gap longer than this multiple of the median spacing reads as no data.
  static let checkGapFactor = 3.0

  /// Alert lanes counted for a lane: a collapsed host takes its own and its children's matched lanes; an expanded
  /// host and a service take their own. `nil` when `lanes` is `nil`.
  public static func alertsForLane(_ lanes: [AlertHistoryLane]?, node: LaneNode, expanded: Bool) -> [AlertHistoryLane]? {
    guard let lanes else { return nil }
    let index = AttributedLanes(lanes)
    let collapsedHost = node.target.kind.known == .host && !expanded
    return collapsedHost ? index.collapsed(node) : index.own(node)
  }

  /// The input for a host or service lane. A host has no checks of its own; collapsed, it is partial ("not
  /// loaded") when any child has endpoints. A service takes one `checks(endpoint)` per endpoint.
  public static func input(node: LaneNode, expanded: Bool, alertLanes: [AlertHistoryLane]?,
                           checks: (String) -> CheckEvidence, noData: [ClosedRange<Double>]?,
                           window: ClosedRange<Double>) -> LaneEvidenceInput {
    if node.target.kind.known == .host {
      return LaneEvidenceInput(
        window: window, alerts: alertsForLane(alertLanes, node: node, expanded: expanded), checks: [],
        checksNotLoaded: !expanded && node.children.contains { !$0.endpoints.isEmpty }, noData: noData,
        preCoverageIsNoData: false, suppressed: node.suppressed)
    }
    return LaneEvidenceInput(
      window: window, alerts: alertsForLane(alertLanes, node: node, expanded: false),
      checks: node.endpoints.map(checks), checksNotLoaded: false, noData: noData, preCoverageIsNoData: false,
      suppressed: node.suppressed)
  }

  /// The input for a domain lane (or the Domains header over all its endpoints): check evidence only, time before
  /// each endpoint's coverage reads as no data, and alerts are `[]` once any endpoint is ready, else `nil`.
  public static func domainInput(endpoints: [String], checks: (String) -> CheckEvidence,
                                 noData: [ClosedRange<Double>]?, window: ClosedRange<Double>) -> LaneEvidenceInput {
    let evidence = endpoints.map(checks)
    let anyReady = evidence.contains { if case .ready = $0 { true } else { false } }
    return LaneEvidenceInput(window: window, alerts: anyReady ? [] : nil, checks: evidence, checksNotLoaded: false,
                             noData: noData, preCoverageIsNoData: true, suppressed: false)
  }

  /// The lane's segments. Per instant: a no-data probe span reads unknown/no data; otherwise the worst of alert
  /// (critical 3, warning or unknown severity 2) and check (failure 3, gap 1) wins; rank 1 reads unknown/no data;
  /// rank 0 reads suppressed for a suppressed lane, else ok. Alerts or no-data not ready → one unknown no-data
  /// segment. An invalid window → an empty result.
  public static func segments(_ input: LaneEvidenceInput) -> LaneEvidenceResult {
    let w = input.window
    guard w.lowerBound.isFinite, w.upperBound.isFinite, w.upperBound > w.lowerBound else {
      return LaneEvidenceResult(segments: [], partial: nil, coverageSince: nil)
    }
    var ready: [CheckSpans] = []
    for check in input.checks {
      if case .ready(_, let payload) = check { ready.append(checkSpans(payload, window: w)) }
    }
    let (partial, coverageSince) = partialOf(input, ready: ready)

    guard let alerts = input.alerts, let noData = input.noData else {
      let whole = LaneSegment(start: w.lowerBound, end: w.upperBound, status: .unknown, cause: .noData, alertnames: [])
      return LaneEvidenceResult(segments: [whole], partial: partial, coverageSince: coverageSince)
    }

    var deltas: [Delta] = []
    func span(_ s: Double, _ e: Double, _ channel: Channel, _ name: String?) {
      guard let clipped = CoreTime.clip(s, e, to: w) else { return }
      deltas.append(Delta(t: clipped.lowerBound, channel: channel, d: 1, name: name))
      deltas.append(Delta(t: clipped.upperBound, channel: channel, d: -1, name: name))
    }
    for lane in alerts {
      let channel: Channel = switch severityRank(lane.severity) {
      case 3: .alertCrit
      case 2: .alertWarn
      default: .alertInfo
      }
      for interval in lane.intervals {
        guard let s = CoreTime.seconds(interval.start), let e = CoreTime.seconds(interval.end), e > s else { continue }
        span(s, e, channel, lane.alertname)
      }
    }
    for spans in ready {
      for fail in spans.fail { span(fail.lowerBound, fail.upperBound, .checkFail, nil) }
      for gap in spans.gap { span(gap.lowerBound, gap.upperBound, .checkGap, nil) }
      if input.preCoverageIsNoData { span(w.lowerBound, spans.coveredFrom ?? w.upperBound, .checkGap, nil) }
    }
    for gap in noData { span(gap.lowerBound, gap.upperBound, .probe, nil) }
    deltas.sort { $0.t < $1.t }

    var count: [Channel: Int] = [:]
    var names: [String: Int] = [:]
    var segments: [LaneSegment] = []
    var i = 0
    var cursor = w.lowerBound
    while cursor < w.upperBound {
      while i < deltas.count, deltas[i].t <= cursor {
        let delta = deltas[i]
        i += 1
        count[delta.channel, default: 0] += delta.d
        if let name = delta.name {
          let n = (names[name] ?? 0) + delta.d
          names[name] = n > 0 ? n : nil
        }
      }
      let next = i < deltas.count ? min(deltas[i].t, w.upperBound) : w.upperBound
      func active(_ channel: Channel) -> Bool { (count[channel] ?? 0) > 0 }

      let status: TargetStatus
      let cause: SegmentCause
      if active(.probe) {
        (status, cause) = (.unknown, .noData)
      } else {
        let a = active(.alertCrit) ? 3 : active(.alertWarn) ? 2 : 0
        let c = active(.checkFail) ? 3 : active(.checkGap) ? 1 : 0
        switch max(a, c) {
        case 3: (status, cause) = (.critical, a == 3 ? .alert : .check)
        case 2: (status, cause) = (.warning, .alert)
        case 1: (status, cause) = (.unknown, .noData)
        default: (status, cause) = input.suppressed ? (.suppressed, .suppressed) : (.ok, .ok)
        }
      }
      let alertnames = names.keys.sorted(by: CodeUnitOrder.less)
      if let last = segments.last, last.status == status, last.cause == cause, last.alertnames == alertnames {
        segments[segments.count - 1] = LaneSegment(start: last.start, end: next, status: status, cause: cause,
                                                   alertnames: alertnames)
      } else {
        segments.append(LaneSegment(start: cursor, end: next, status: status, cause: cause, alertnames: alertnames))
      }
      cursor = next
    }
    return LaneEvidenceResult(segments: segments, partial: partial, coverageSince: coverageSince)
  }

  /// Spans of `window` with no evidence: the complement of the probe's coverage, where each non-null point covers
  /// `[t, t + min(gap to next point, 2 × step))`, cut at `min(probe.fetchedAt, alertsFetchedAt)`. `nil` for a `nil`
  /// probe (the probe has not loaded); `[]` for an invalid window. Point timestamps are epoch milliseconds.
  public static func noDataSpans(probe: HistoryPayload?, window: ClosedRange<Double>,
                                 alertsFetchedAt: WireTimestamp? = nil) -> [ClosedRange<Double>]? {
    guard let probe else { return nil }
    guard window.lowerBound.isFinite, window.upperBound.isFinite, window.upperBound > window.lowerBound else {
      return []
    }
    let dataEnd = min(CoreTime.seconds(probe.fetchedAt) ?? .infinity,
                      alertsFetchedAt.flatMap(CoreTime.seconds) ?? .infinity)
    let rawStep = probe.effectiveStepSeconds
    let step = rawStep.isFinite && rawStep > 0 ? rawStep : 60
    let tolerance = 2 * step

    var covered: [(start: Double, end: Double)] = []
    for series in probe.series {
      let points = series.points.filter { $0.t.isFinite }
      for (index, point) in points.enumerated() where point.v != nil {
        let t = point.t / 1000
        let span = index + 1 < points.count ? min(points[index + 1].t / 1000 - t, tolerance) : tolerance
        let end = min(t + span, dataEnd)
        if end > t { covered.append((t, end)) }
      }
    }
    if probe.series.count > 1 {
      covered = covered.enumerated().sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }
        .map(\.element)
    }

    var out: [ClosedRange<Double>] = []
    var cursor = window.lowerBound
    for span in covered {
      if span.start > cursor, let gap = CoreTime.clip(cursor, span.start, to: window) { out.append(gap) }
      if span.end > cursor { cursor = span.end }
      if cursor >= window.upperBound { break }
    }
    if cursor < window.upperBound { out.append(max(cursor, window.lowerBound)...window.upperBound) }
    return out
  }

  /// The segment with `start <= t < end` by binary search; `t == last.end` returns the last segment; `nil` for an
  /// empty list or `t` outside the segments.
  public static func segment(at t: Double, in segments: [LaneSegment]) -> LaneSegment? {
    guard let first = segments.first, let last = segments.last, t >= first.start, t <= last.end else { return nil }
    if t == last.end { return last }
    var lo = 0
    var hi = segments.count - 1
    while lo < hi {
      let mid = (lo + hi + 1) / 2
      if segments[mid].start <= t { lo = mid } else { hi = mid - 1 }
    }
    return segments[lo]
  }

  // MARK: Internals

  /// The status rank an alert severity contributes: critical 3, info `nil` (listed, no status change), warning and
  /// every other value (unknown, or outside the contract) 2.
  static func severityRank(_ severity: OpenEnum<HistorySeverity>) -> Int? {
    switch severity.known {
    case .critical: 3
    case .info: nil
    default: 2
    }
  }

  enum Channel: Hashable { case alertCrit, alertWarn, alertInfo, checkFail, checkGap, probe }

  struct Delta {
    let t: Double
    let channel: Channel
    let d: Int
    let name: String?
  }

  struct CheckSpans {
    var fail: [ClosedRange<Double>]
    var gap: [ClosedRange<Double>]
    /// The first result time, or `fetchedAt` with no results; `nil` when neither parses.
    var coveredFrom: Double?
  }

  static func checkSpans(_ payload: EndpointHistoryPayload, window: ClosedRange<Double>) -> CheckSpans {
    var parsed: [(t: Double, ok: Bool, order: Int)] = []
    for (order, result) in payload.results.enumerated() {
      if let t = CoreTime.seconds(result.timestamp) { parsed.append((t, result.success, order)) }
    }
    parsed.sort { ($0.t, $0.order) < ($1.t, $1.order) }
    // The last entry per duplicate timestamp wins.
    let results = parsed.indices.filter { $0 == parsed.count - 1 || parsed[$0 + 1].t != parsed[$0].t }
      .map { parsed[$0] }
    let n = results.count
    let fetched = CoreTime.seconds(payload.fetchedAt) ?? results.last?.t
    guard n > 0 else { return CheckSpans(fail: [], gap: [], coveredFrom: fetched) }

    var spacings: [Double] = []
    for index in 1..<n { spacings.append(results[index].t - results[index - 1].t) }
    spacings.sort()
    let median: Double? = n < 2 ? nil : {
      let mid = spacings.count / 2
      return spacings.count % 2 == 1 ? spacings[mid] : (spacings[mid - 1] + spacings[mid]) / 2
    }()
    let limit = median.map { checkGapFactor * $0 } ?? .infinity

    var fail: [ClosedRange<Double>] = []
    var gap: [ClosedRange<Double>] = []
    for index in 0..<n {
      let (t, ok, _) = results[index]
      let next = index < n - 1 ? results[index + 1].t : max(t, fetched ?? t)
      let coveredEnd = if let median, next - t > limit { t + median } else { next }
      if !ok, let clipped = CoreTime.clip(t, coveredEnd, to: window) { fail.append(clipped) }
      if coveredEnd < next, let clipped = CoreTime.clip(coveredEnd, next, to: window) { gap.append(clipped) }
    }
    for incident in payload.incidents {
      guard let s = CoreTime.seconds(incident.start), let e = CoreTime.seconds(incident.end), e > s else { continue }
      if let clipped = CoreTime.clip(s, fetched.map { min(e, $0) } ?? e, to: window) { fail.append(clipped) }
    }
    return CheckSpans(fail: fail, gap: gap, coveredFrom: results[0].t)
  }

  static func partialOf(_ input: LaneEvidenceInput, ready: [CheckSpans]) -> (PartialReason?, Double?) {
    var reasons = Set<String>()
    if input.checksNotLoaded { reasons.insert(PartialReason.notLoaded.rawValue) }
    for check in input.checks {
      switch check {
      case .notLoaded: reasons.insert(PartialReason.notLoaded.rawValue)
      case .loading: reasons.insert(PartialReason.loading.rawValue)
      case .unavailable, .error: reasons.insert(PartialReason.evidenceUnavailable.rawValue)
      case .ready: break
      }
    }
    var since: Double?
    if !ready.isEmpty {
      let anyNil = ready.contains { $0.coveredFrom == nil }
      since = anyNil ? nil : ready.compactMap(\.coveredFrom).max()
      if since.map({ $0 > input.window.lowerBound }) ?? true {
        reasons.insert(PartialReason.coverageLimited.rawValue)
        if since == nil { since = input.window.upperBound }
      }
    }
    let precedence: [PartialReason] = [.evidenceUnavailable, .loading, .notLoaded, .coverageLimited]
    let partial = precedence.first { reasons.contains($0.rawValue) }
    return (partial, partial == .coverageLimited ? since : nil)
  }
}
