import AppShell
import MonitoringCore
import PulseKit
import SwiftUI

/// One target detail section's content. Read-only: the only outward actions are navigation, the "Show in Alerts"
/// route and opening a policy-checked external link on an explicit tap.
struct TargetDetailSectionContent: View {
  let section: TargetDetailSection
  let key: TargetKey
  let model: TargetDetailModel
  let facts: TargetFacts?
  /// The charts not omitted by their loaders.
  let charts: [ChartSpec]
  let showsHostLink: Bool
  /// Content comes from memory, not current data.
  let isLastSeen: Bool
  let session: MonitoringSession
  let onShowInAlerts: @MainActor () -> Void
  let onChartAppear: @MainActor (ChartSpec) -> Void
  let onChartDisappear: @MainActor (ChartSpec) -> Void

  var body: some View {
    switch section {
    case .status:
      TargetStatusSection(key: key, model: model, isLastSeen: isLastSeen, session: session)
    case .signals:
      TargetSignalsSection(model: model, isLastSeen: isLastSeen, clock: session.clock)
    case .alerts:
      TargetAlertsSection(model: model, isLastSeen: isLastSeen, overview: session.overview.value,
                          clock: session.clock, onShowInAlerts: onShowInAlerts)
    case .checks:
      TargetChecksSection(key: key, model: model, isLastSeen: isLastSeen, clock: session.clock)
    case .facts:
      TargetFactsSection(key: key, model: model, facts: facts, showsHostLink: showsHostLink,
                         overview: session.overview.value, estate: session.estate.value)
    case .artifacts:
      TargetArtifactsSection(facts: facts, estate: session.estate.value)
    case .services:
      TargetServicesSection(model: model, overview: session.overview.value, estate: session.estate.value)
    case .charts:
      VStack(alignment: .leading, spacing: 16) {
        ForEach(charts, id: \.id) { spec in
          HistoryChart(loader: session.history(spec), clock: session.clock)
            .onAppear { onChartAppear(spec) }
            .onDisappear { onChartDisappear(spec) }
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("targetDetail.charts")
    case .links:
      TargetLinksSection(links: model.links)
    }
  }
}

/// Last-seen lists are never presented as current.
private struct RememberedMarker: View {
  let isLastSeen: Bool
  let clock: EstateClock
  let identifier: String

  var body: some View {
    if isLastSeen {
      PartMarker(state: .unavailable(lastGoodAt: nil, message: nil), source: MonitoringStrings.targetRemembered,
                 clock: clock, identifier: identifier)
    }
  }
}

/// A status presentation's tone and symbol under another label.
private func relabelled(_ base: StatusPresentation, _ label: LocalizedStringResource) -> StatusPresentation {
  StatusPresentation(tone: base.tone, label: label, symbol: base.symbol, variant: base.variant)
}

// MARK: Status

private struct TargetStatusSection: View {
  let key: TargetKey
  let model: TargetDetailModel
  let isLastSeen: Bool
  let session: MonitoringSession

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      StatusLabel(StatusTables.targetStatus(.known(model.status)))
        .font(.title3)
        .accessibilityIdentifier("targetDetail.status")
      PartMarker(state: model.evidence, source: MonitoringStrings.targetEvidence, clock: session.clock,
                 identifier: "targetDetail.evidence.partMarker")
      KeyValueRow(label: Text(MonitoringStrings.targetSuppression), value: suppressionText,
                  identifier: "targetDetail.suppression")
      KeyValueRowView(label: Text(MonitoringStrings.targetLiveLabel), identifier: "targetDetail.live") {
        VStack(alignment: .leading, spacing: 4) {
          StatusLabel(Self.livePresentation(model.live))
          if !isLastSeen {
            EstateLiveBadge(live: TargetDetailFacts.estateLive(key: key, estate: session.estate.value))
          }
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var suppressionText: String {
    guard let suppression = model.suppression else { return String(localized: MonitoringStrings.targetNotSuppressed) }
    let rationale = suppression.rationale.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      ? String(localized: MonitoringStrings.noRationale) : suppression.rationale
    return String(localized: MonitoringStrings.targetSuppressionValue(suppression.class, rationale))
  }

  /// `true` → healthy, `false` → unhealthy, `nil` → unknown (never healthy).
  static func livePresentation(_ live: Bool?) -> StatusPresentation {
    switch live {
    case true?: relabelled(StatusTables.targetStatus(.known(StatusTables.health(.known(.healthy)))),
                           MonitoringStrings.live)
    case false?: relabelled(StatusTables.targetStatus(.known(StatusTables.health(.known(.unhealthy)))),
                            MonitoringStrings.notLive)
    case nil: relabelled(StatusTables.targetStatus(.known(StatusTables.health(.known(.unknown)))),
                         MonitoringStrings.liveUnknown)
    }
  }
}

// MARK: Signals

private struct TargetSignalsSection: View {
  let model: TargetDetailModel
  let isLastSeen: Bool
  let clock: EstateClock

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      RememberedMarker(isLastSeen: isLastSeen, clock: clock, identifier: "targetDetail.signals.remembered")
      if model.signals.isEmpty {
        Text(MonitoringStrings.emptyTitle(.noSignals)).foregroundStyle(Tone.supportingText)
      }
      ForEach(Array(model.signals.enumerated()), id: \.element.id) { index, signal in
        SignalRowView(signal: signal, clock: clock)
          .accessibilityIdentifier("targetDetail.signal.\(index)")
      }
      IncompleteMarker(count: model.signals.count, cap: model.signalsMayBeIncomplete ? model.signals.count : Int.max,
                       identifier: "targetDetail.signals.incomplete")
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("targetDetail.signals")
  }
}

private struct SignalRowView: View {
  let signal: SignalRow
  let clock: EstateClock

  var body: some View {
    if let text = Self.valueText(signal) {
      KeyValueRow(label: Text(verbatim: signal.label), value: text, identifier: "targetDetail.signal.value")
    } else {
      KeyValueRowView(label: Text(verbatim: signal.label), identifier: "targetDetail.signal.value") {
        VStack(alignment: .leading, spacing: 2) {
          Text(MonitoringStrings.statUnavailable)
          if let message = signal.part.message, !message.isEmpty {
            Text(verbatim: message).font(.footnote).foregroundStyle(Tone.supportingText)
              .fixedSize(horizontal: false, vertical: true)
          }
          Text(Self.lastGood(signal.part.lastGoodAt, clock: clock)).font(.footnote)
            .foregroundStyle(Tone.supportingText)
        }
      }
    }
  }

  /// The formatted value, or `nil` when it is missing or its part is not current or stale.
  static func valueText(_ signal: SignalRow) -> String? {
    switch signal.part {
    case .unavailable, .notConfigured: return nil
    case .current, .stale: break
    }
    switch signal.value {
    case .number(let number)?: return ChartSeries.formatValue(number, unit: signal.unit)
    case .bool(let flag)?: return flag ? "true" : "false"
    case .string(let text)?: return text
    case .null?, nil: return nil
    }
  }

  static func lastGood(_ date: Date?, clock: EstateClock) -> LocalizedStringResource {
    guard let date else { return MonitoringStrings.lastGoodUnavailable }
    return MonitoringStrings.lastGood(PartMarker.lastGoodText(date, clock: clock))
  }
}

// MARK: Alerts

private struct TargetAlertsSection: View {
  let model: TargetDetailModel
  let isLastSeen: Bool
  let overview: OverviewSnapshotV2?
  let clock: EstateClock
  let onShowInAlerts: @MainActor () -> Void

  var body: some View {
    let part = overview.map { PartState(compat: $0.sources.alerts) } ?? .unavailable(lastGoodAt: nil, message: nil)
    VStack(alignment: .leading, spacing: 8) {
      RememberedMarker(isLastSeen: isLastSeen, clock: clock, identifier: "targetDetail.alerts.remembered")
      if model.alerts.isEmpty {
        if part.isCurrent || isLastSeen {
          Text(MonitoringStrings.noTargetAlerts).foregroundStyle(Tone.supportingText)
        } else {
          PartMarker(state: part, source: MonitoringStrings.sourceAlertmanager, clock: clock,
                     identifier: "targetDetail.alerts.partMarker")
        }
      }
      ForEach(Array(model.alerts.enumerated()), id: \.element.fingerprint) { index, alert in
        DestinationRow(destination: .alert(fingerprint: alert.fingerprint)) {
          TargetAlertRow(alert: alert, clock: clock)
        }
        .accessibilityIdentifier("targetDetail.alert.\(index)")
      }
      IncompleteMarker(count: model.alerts.count, cap: model.alertsMayBeIncomplete ? model.alerts.count : Int.max,
                       identifier: "targetDetail.alerts.incomplete")
      Button { onShowInAlerts() } label: { Text(MonitoringStrings.targetShowInAlerts) }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("targetDetail.alerts.showInAlerts")
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("targetDetail.alerts")
  }
}

private struct TargetAlertRow: View {
  let alert: OverviewAlertSummary
  let clock: EstateClock

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      AdaptiveStack(verticalAlignment: .center, spacing: 8) {
        StatusLabel(StatusTables.alertSeverity(alert.severity.rawValue))
        Text(verbatim: alert.name).font(.body.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
        if alert.acked == true {
          Text(MonitoringStrings.acknowledged).font(.caption).foregroundStyle(Tone.supportingText)
        }
      }
      TimelineView(.everyMinute) { context in
        Text(Self.startedText(alert.startsAt, clock: clock, now: context.date)).font(.subheadline)
          .foregroundStyle(Tone.supportingText).fixedSize(horizontal: false, vertical: true)
      }
      if let summary = alert.summary, !summary.isEmpty {
        Text(verbatim: summary).fixedSize(horizontal: false, vertical: true)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .contentShape(Rectangle())
  }

  static func startedText(_ startsAt: WireTimestamp, clock: EstateClock, now: Date) -> LocalizedStringResource {
    guard let date = startsAt.date else { return MonitoringStrings.targetStartTimeUnavailable }
    return MonitoringStrings.targetStarted(PartMarker.lastGoodText(date, clock: clock), clock.relative(date, now: now))
  }
}

// MARK: Checks

private struct TargetChecksSection: View {
  let key: TargetKey
  let model: TargetDetailModel
  let isLastSeen: Bool
  let clock: EstateClock

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      RememberedMarker(isLastSeen: isLastSeen, clock: clock, identifier: "targetDetail.checks.remembered")
      if model.checks.isEmpty {
        Text(MonitoringStrings.emptyTitle(.noChecks)).foregroundStyle(Tone.supportingText)
      }
      ForEach(Array(model.checks.enumerated()), id: \.element.id) { index, row in
        Group {
          if let owner = TargetDetailContent.checkDestination(row, key: key) {
            DestinationRow(destination: .target(owner)) { CheckRowView(row: row, clock: clock) }
          } else {
            CheckRowView(row: row, clock: clock)
          }
        }
        .accessibilityIdentifier("targetDetail.check.\(index)")
      }
      IncompleteMarker(count: model.checks.count, cap: model.checksMayBeIncomplete ? model.checks.count : Int.max,
                       identifier: "targetDetail.checks.incomplete")
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("targetDetail.checks")
  }
}

private struct CheckRowView: View {
  let row: CheckRow
  let clock: EstateClock

  var body: some View {
    AdaptiveStack(spacing: 8) {
      StatusLabel(Self.result(row.success))
      Text(verbatim: row.endpoint).font(.body.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
      time.font(.subheadline).foregroundStyle(Tone.supportingText).fixedSize(horizontal: false, vertical: true)
      duration.font(.subheadline).monospacedDigit().foregroundStyle(Tone.supportingText)
        .accessibilityLabel(row.durationMs == nil ? Text(MonitoringStrings.targetCheckNoDuration) : duration)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }

  private var time: Text {
    guard let date = row.observedAt else { return Text(MonitoringStrings.targetCheckTimeUnavailable) }
    return Text(verbatim: PartMarker.lastGoodText(date, clock: clock))
  }

  private var duration: Text {
    guard let text = Self.durationText(row.durationMs) else { return Text(verbatim: EstateClock.unparseable) }
    return Text(MonitoringStrings.targetCheckDuration(text))
  }

  /// The response time in whole or tenth milliseconds, or `nil` when absent or not finite.
  static func durationText(_ ms: Double?) -> String? {
    guard let ms, ms.isFinite else { return nil }
    return ms.formatted(.number.precision(.fractionLength(0...1)).grouping(.never).locale(Locale(identifier: "en_US")))
  }

  /// Succeeded, Failed, or Result unavailable for a check with no result (never success).
  static func result(_ success: Bool?) -> StatusPresentation {
    let base = StatusTables.targetStatus(.known(StatusTables.checkResult(success)))
    switch success {
    case true?: return relabelled(base, MonitoringStrings.targetCheckSucceeded)
    case false?: return relabelled(base, MonitoringStrings.targetCheckFailed)
    case nil: return relabelled(base, MonitoringStrings.targetCheckUnavailable)
    }
  }
}

// MARK: Declared facts

private struct TargetFactsSection: View {
  let key: TargetKey
  let model: TargetDetailModel
  let facts: TargetFacts?
  let showsHostLink: Bool
  let overview: OverviewSnapshotV2?
  let estate: EstatePayload?

  var body: some View {
    let rows = TargetFactsSection.rows(facts)
    VStack(alignment: .leading, spacing: 8) {
      KeyValueRow(label: Text(MonitoringStrings.targetFactCanonicalID), value: key.id, monospaced: true,
                  identifier: "targetDetail.fact.canonical")
      if rows.isEmpty, showsHostLink, let parent = model.parent { ownerRow(parent, name: parent.id) }
      ForEach(Array(rows.enumerated()), id: \.element.id) { index, fact in
        if fact.term == .host, key.kind == .service, showsHostLink, let parent = model.parent {
          ownerRow(parent, name: Self.valueText(fact.value))
        } else {
          KeyValueRow(label: Text(Self.label(fact.term, kind: key.kind)), value: Self.valueText(fact, facts: facts),
                      identifier: "targetDetail.fact.\(index)")
        }
        if fact.term == .addresses, case .list(let items) = fact.value {
          IncompleteMarker(count: items.count, cap: ContractLimits.hostAddresses,
                           identifier: "targetDetail.fact.addresses.incomplete")
        }
      }
      if let provenance = facts?.estateHost?.provenance ?? facts?.estateService?.provenance {
        KeyValueRow(label: Text(MonitoringStrings.targetFactDeclaredAt), value: ProvenanceText.text(provenance),
                    monospaced: true, identifier: "targetDetail.fact.declaredAt")
      }
      if let suppressed = facts?.estateHost?.suppressed ?? facts?.estateService?.suppressed {
        KeyValueRow(label: Text(MonitoringStrings.targetSuppression),
                    value: String(localized: MonitoringStrings.targetSuppressionValue(
                      suppressed.class.rawValue, suppressed.rationale)),
                    identifier: "targetDetail.fact.suppression")
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("targetDetail.facts")
  }

  private func ownerRow(_ parent: TargetKey, name: String) -> some View {
    DestinationRow(destination: .target(parent)) {
      KeyValueRowView(label: Text(MonitoringStrings.targetFactOwningHost), identifier: "targetDetail.hostLink.row") {
        Text(verbatim: name).fixedSize(horizontal: false, vertical: true)
      }
    }
    .accessibilityIdentifier("targetDetail.hostLink")
  }

  /// The declared facts of the estate entity, in the web's order; `[]` when the estate does not declare it.
  static func rows(_ facts: TargetFacts?) -> [DeclaredFact] {
    if let host = facts?.estateHost { return DeclaredFacts.host(host) }
    if let service = facts?.estateService { return DeclaredFacts.service(service) }
    return []
  }

  /// A term's label; a service's host reads "Owning host".
  static func label(_ term: DeclaredTerm, kind: TargetKey.Kind) -> LocalizedStringResource {
    term == .host && kind == .service ? MonitoringStrings.targetFactOwningHost : MonitoringStrings.targetFactTerm(term)
  }

  /// A fact's display text; an unknown collection class reads "Generic host".
  static func valueText(_ fact: DeclaredFact, facts: TargetFacts?) -> String {
    if fact.term == .collectionClass, let host = facts?.estateHost, host.collectionClass.known == nil {
      return String(localized: MonitoringStrings.targetGenericHost)
    }
    return valueText(fact.value)
  }

  /// The web entity page's value text. Credentials are already display text.
  static func valueText(_ value: DeclaredValue) -> String {
    switch value {
    case .text(let text): return text
    case .list(let items): return items.joined(separator: ", ")
    case .yesNo(let flag):
      return String(localized: flag ? MonitoringStrings.routingYes : MonitoringStrings.routingNo)
    case .none: return String(localized: MonitoringStrings.targetFactNone)
    case .notConfigured: return String(localized: MonitoringStrings.targetFactNotConfigured)
    case .notDeclared: return String(localized: MonitoringStrings.targetFactNotDeclared)
    case .backupFreshness(let signal, let threshold, let interval, let hasCommand):
      let suffix = hasCommand ? String(localized: MonitoringStrings.targetBackupWithCommand) : ""
      return String(localized: MonitoringStrings.targetBackupFreshness(signal, threshold, interval, suffix))
    case .commandSignals(let signals):
      return signals.map { signal in
        let base = String(localized: MonitoringStrings.targetCommandSignal(signal.name, signal.interval,
                                                                            signal.command))
        guard let credential = signal.credential else { return base }
        return base + String(localized: MonitoringStrings.targetCommandCredential(credential))
      }.joined(separator: "\n")
    }
  }
}

// MARK: Monitoring artifacts

private struct TargetArtifactsSection: View {
  let facts: TargetFacts?
  let estate: EstatePayload?

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if let host = facts?.estateHost {
        group(MonitoringStrings.targetScrapeTargets, identifier: "targetDetail.artifacts.scrapeTargets",
              isEmpty: host.scrapeTargets.isEmpty) {
          ForEach(Array(Self.scrapeRows(host, estate: estate).enumerated()), id: \.element.id) { _, row in
            ScrapeTargetRowView(row: row)
          }
        }
      }
      if let service = facts?.estateService {
        group(MonitoringStrings.targetGatusEndpoints, identifier: "targetDetail.artifacts.gatus",
              isEmpty: service.gatusEndpoints.isEmpty) {
          ForEach(Array(service.gatusEndpoints.enumerated()), id: \.offset) { _, endpoint in
            Text(verbatim: endpoint).font(.body.monospaced()).fixedSize(horizontal: false, vertical: true)
              .textSelection(.enabled)
          }
        }
        group(MonitoringStrings.targetEndpointAlerts, identifier: "targetDetail.artifacts.endpointAlerts",
              isEmpty: service.alerts.isEmpty) {
          ForEach(Array(service.alerts.enumerated()), id: \.offset) { _, binding in
            Text(verbatim: Self.endpointAlertText(binding)).fixedSize(horizontal: false, vertical: true)
          }
        }
      }
      let artifacts = facts?.estateHost?.artifacts ?? facts?.estateService?.artifacts ?? []
      group(MonitoringStrings.targetRenderedArtifacts, identifier: "targetDetail.artifacts.rendered",
            isEmpty: artifacts.isEmpty) {
        ForEach(Array(artifacts.enumerated()), id: \.offset) { _, artifact in
          Text(verbatim: artifact).font(.body.monospaced()).fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("targetDetail.artifacts")
  }

  private func group<Content: View>(_ title: LocalizedStringResource, identifier: String, isEmpty: Bool,
                                    @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
      if isEmpty {
        Text(MonitoringStrings.targetNoneDeclared).foregroundStyle(Tone.supportingText)
      } else {
        content()
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier(identifier)
  }

  /// Scrape rows with health from the current comparison; without an estate value every row reads unknown.
  static func scrapeRows(_ host: EstateHost, estate: EstatePayload?) -> [ScrapeTargetRow] {
    guard let estate else { return [] }
    return ScrapeHealth.rows(host: host, payload: estate)
  }

  /// The binding's description (or its type), marked when disabled.
  static func endpointAlertText(_ binding: ServiceAlertBinding) -> String {
    let text = binding.description.flatMap { $0.isEmpty ? nil : $0 } ?? binding.type
    return binding.enabled == false ? String(localized: MonitoringStrings.targetEndpointAlertDisabledText(text)) : text
  }
}

private struct ScrapeTargetRowView: View {
  let row: ScrapeTargetRow

  var body: some View {
    AdaptiveStack(verticalAlignment: .center, spacing: 8) {
      Text(MonitoringStrings.targetScrapeTarget(row.target.job, row.target.instance)).font(.body.monospaced())
        .fixedSize(horizontal: false, vertical: true)
      StatusLabel(relabelled(StatusTables.targetStatus(.known(row.status)),
                             MonitoringStrings.targetScrapeHealth(row.labelKey)))
    }
    .accessibilityElement(children: .combine)
  }
}

// MARK: Services

private struct TargetServicesSection: View {
  let model: TargetDetailModel
  let overview: OverviewSnapshotV2?
  let estate: EstatePayload?

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if model.children.isEmpty {
        Text(MonitoringStrings.targetNoneDeclared).foregroundStyle(Tone.supportingText)
      }
      ForEach(Array(model.children.enumerated()), id: \.element) { index, child in
        let facts = TargetFacts.capture(child, overview: overview, estate: estate)
        DestinationRow(destination: .target(child)) {
          AdaptiveStack(verticalAlignment: .center, spacing: 8) {
            Text(verbatim: facts?.name ?? child.id).fixedSize(horizontal: false, vertical: true)
            StatusLabel(StatusTables.targetStatus(facts?.overviewService?.status ?? .known(.unknown)))
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(Rectangle())
        }
        .accessibilityIdentifier("targetDetail.service.\(index)")
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("targetDetail.services")
  }
}

// MARK: External links

private struct TargetLinksSection: View {
  let links: [ExternalLink]
  @Environment(\.openURL) private var openURL

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ForEach(links) { link in
        // `link.url` already passed the external link policy (http or https, a host, no user info).
        if let url = link.url {
          VStack(alignment: .leading, spacing: 2) {
            Button {
              openURL(url)
            } label: {
              Label { Text(MonitoringStrings.targetLinkLabel(link.kind)) } icon: {
                Image(systemName: "arrow.up.right.square")
              }
            }
            .accessibilityHint(Text(MonitoringStrings.targetOpensInBrowser))
            .accessibilityValue(Text(verbatim: url.absoluteString))
            .accessibilityIdentifier("targetDetail.link.\(link.kind.rawValue)")
            if let host = url.host(percentEncoded: false) {
              Text(verbatim: host).font(.footnote).foregroundStyle(Tone.supportingText)
                .accessibilityHidden(true)
            }
          }
        } else {
          AdaptiveStack(spacing: 8) {
            Text(MonitoringStrings.targetLinkLabel(link.kind))
            Text(MonitoringStrings.targetLinkUnavailable).foregroundStyle(Tone.supportingText)
          }
          .accessibilityElement(children: .combine)
          .accessibilityIdentifier("targetDetail.link.unavailable")
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}
