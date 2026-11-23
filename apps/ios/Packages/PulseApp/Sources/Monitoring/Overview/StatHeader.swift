import AppShell
import MonitoringCore
import PulseKit
import SwiftUI

/// The whole-estate totals: five stat cards in the web's order (Hosts, Services, Firing, Coverage, Engine). Missing
/// coverage or engine evidence reads as unavailable, never as zero gaps or OK.
struct StatHeader: View {
  let stats: OverviewStats
  let clock: EstateClock
  @ScaledMetric(relativeTo: .body) private var minCardWidth: CGFloat = 160

  var body: some View {
    LazyVGrid(columns: [GridItem(.adaptive(minimum: minCardWidth), alignment: .topLeading)],
              alignment: .leading, spacing: 12) {
      StatCard(kind: "hosts", title: MonitoringStrings.statHosts) {
        StatusCountList(counts: stats.hosts)
        Text(MonitoringStrings.hostsRollup).statDetail()
      }
      StatCard(kind: "services", title: MonitoringStrings.statServices) {
        StatusCountList(counts: stats.services)
      }
      StatCard(kind: "firing", title: MonitoringStrings.statFiring) {
        FiringCounts(stats: stats)
        PartMarker(state: stats.alertsPart, source: MonitoringStrings.sourceAlertmanager, clock: clock,
                   identifier: "overview.stat.firing.part")
      }
      StatCard(kind: "coverage", title: MonitoringStrings.statCoverage) {
        CoverageCard(coverage: stats.coverage, clock: clock)
      }
      StatCard(kind: "engine", title: MonitoringStrings.statEngine) {
        EngineCard(engine: stats.engine, clock: clock)
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(MonitoringStrings.estateStatistics))
    .accessibilityIdentifier("overview.stats")
  }

  /// "Last good <time>", or "Last good time unavailable".
  static func lastGoodText(_ date: Date?, clock: EstateClock) -> String {
    guard let date else { return String(localized: MonitoringStrings.lastGoodUnavailable) }
    return String(localized: MonitoringStrings.lastGood(clock.format(date)))
  }

  /// "Stale — Last good …" or "Not current — Last good …" for a retained, non-current value; `nil` when current.
  static func qualifier(_ part: PartState, clock: EstateClock) -> String? {
    let lastGood = lastGoodText(part.lastGoodAt, clock: clock)
    switch part {
    case .current: return nil
    case .stale: return String(localized: MonitoringStrings.evidenceStale(lastGood))
    case .unavailable, .notConfigured: return String(localized: MonitoringStrings.evidenceNotCurrent(lastGood))
    }
  }

  /// The engine line: OK or degraded only when current; otherwise not configured or unavailable.
  static func enginePresentation(_ engine: EngineStat) -> (status: TargetStatus, label: LocalizedStringResource) {
    switch engine {
    case .available(let ok, _, .current):
      ok ? (.ok, MonitoringStrings.engineOK) : (.warning, MonitoringStrings.engineDegraded)
    case .available(_, _, .notConfigured), .unavailable(.notConfigured):
      (.unknown, MonitoringStrings.engineNotConfigured)
    default:
      (.unknown, MonitoringStrings.engineUnavailable)
    }
  }
}

/// One titled card, a VoiceOver container labelled with its title.
private struct StatCard<Content: View>: View {
  let kind: String
  let title: LocalizedStringResource
  @ViewBuilder let content: () -> Content

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title).font(.caption.weight(.medium)).foregroundStyle(Tone.supportingText)
      content()
    }
    .frame(maxWidth: .infinity, alignment: .topLeading)
    .padding(12)
    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(title))
    .accessibilityIdentifier("overview.stat.\(kind)")
  }
}

/// One status label per status, worst first: "2 Critical", "0 Warning", ….
private struct StatusCountList: View {
  let counts: StatusCounts

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      ForEach(OverviewGrid.sortOrder, id: \.self) { status in
        CountLabel(status: status, count: Self.count(counts, status))
      }
    }
  }

  static func count(_ counts: StatusCounts, _ status: TargetStatus) -> Int {
    switch status {
    case .ok: counts.ok
    case .warning: counts.warning
    case .critical: counts.critical
    case .unknown: counts.unknown
    case .suppressed: counts.suppressed
    }
  }
}

/// A target-status label whose text carries a count.
private struct CountLabel: View {
  let status: TargetStatus
  let count: Int

  var body: some View {
    let base = StatusTables.targetStatus(.known(status))
    StatusLabel(StatusPresentation(tone: base.tone,
                                   label: MonitoringStrings.countStatus(count, String(localized: base.label)),
                                   symbol: base.symbol, variant: base.variant))
  }
}

/// Firing severities, then the outline silenced and inhibited counts.
private struct FiringCounts: View {
  let stats: OverviewStats

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      severity("critical", stats.firing.critical)
      severity("warning", stats.firing.warning)
      severity("info", stats.firing.info)
      Text(MonitoringStrings.silencedCount(stats.silenced)).outlineCount()
      Text(MonitoringStrings.inhibitedCount(stats.inhibited)).outlineCount()
    }
  }

  private func severity(_ raw: String, _ count: Int) -> some View {
    let base = StatusTables.alertSeverity(raw)
    return StatusLabel(StatusPresentation(tone: base.tone,
                                          label: MonitoringStrings.statusCount(String(localized: base.label), count),
                                          symbol: base.symbol, variant: base.variant))
  }
}

/// The coverage card: gaps (a warning when non-zero), covered and extras, and the qualifier for a retained value;
/// "Coverage unavailable" with the message when there is no value.
private struct CoverageCard: View {
  let coverage: CoverageStat
  let clock: EstateClock

  var body: some View {
    switch coverage {
    case .available(let covered, let gaps, let extras, let part):
      if gaps > 0 {
        let base = StatusTables.targetStatus(.known(.warning))
        StatusLabel(StatusPresentation(tone: base.tone, label: MonitoringStrings.gapsCount(gaps), symbol: base.symbol,
                                       variant: base.variant))
      } else {
        Text(MonitoringStrings.gapsCount(gaps)).outlineCount()
      }
      Text(MonitoringStrings.coveredExtras(covered, extras)).statDetail()
      if let qualifier = StatHeader.qualifier(part, clock: clock) {
        Text(verbatim: qualifier).statDetail()
      }
    case .unavailable(let part, let message):
      let base = StatusTables.targetStatus(.known(.unknown))
      StatusLabel(StatusPresentation(tone: base.tone, label: MonitoringStrings.coverageUnavailable,
                                     symbol: base.symbol, variant: base.variant))
      Text(verbatim: message).statDetail()
      if let lastGood = part.lastGoodAt {
        Text(verbatim: StatHeader.lastGoodText(lastGood, clock: clock)).statDetail()
      }
    }
  }
}

/// The engine card: OK or degraded with its problems when current; otherwise not configured or unavailable with
/// the last good time when known.
private struct EngineCard: View {
  let engine: EngineStat
  let clock: EstateClock

  var body: some View {
    let presentation = StatHeader.enginePresentation(engine)
    let base = StatusTables.targetStatus(.known(presentation.status))
    StatusLabel(StatusPresentation(tone: base.tone, label: presentation.label, symbol: base.symbol,
                                   variant: base.variant))
    if case .available(false, let problems, .current) = engine, !problems.isEmpty {
      Text(verbatim: problems.joined(separator: "; ")).statDetail()
    }
    if let lastGood = Self.part(engine).lastGoodAt, !Self.part(engine).isCurrent {
      Text(verbatim: StatHeader.lastGoodText(lastGood, clock: clock)).statDetail()
    }
  }

  private static func part(_ engine: EngineStat) -> PartState {
    switch engine {
    case .available(_, _, let part), .unavailable(let part): part
    }
  }
}

private extension View {
  /// Small supporting text that wraps in full.
  func statDetail() -> some View {
    font(.caption).foregroundStyle(Tone.supportingText).fixedSize(horizontal: false, vertical: true)
  }

  /// An outline count badge ("Silenced 2", "Gaps 0").
  func outlineCount() -> some View {
    font(.caption.monospacedDigit())
      .padding(.horizontal, 6)
      .padding(.vertical, 2)
      .overlay(Capsule().strokeBorder(.secondary))
  }
}
