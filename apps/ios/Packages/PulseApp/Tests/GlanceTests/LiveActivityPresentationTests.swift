import Foundation
import GlanceCore
import PulseKit
import StatusUI
import Testing
@testable import GlanceWidgetsUI

/// The pure Live Activity presentation: the Acknowledge gate, the state chips, the VoiceOver label and the detail
/// link.
@Suite struct LiveActivityPresentationTests {
  static let server = GlanceServerKey(UUID(uuidString: "00000000-0000-4000-8000-0000000000E1")!)
  static let other = GlanceServerKey(UUID(uuidString: "00000000-0000-4000-8000-0000000000E2")!)
  static let fingerprint = "0000000000000001"
  static let attributes = AlertActivityAttributes(server: server, fingerprint: fingerprint)

  static var utc: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
  }

  /// 2026-01-01 12:00 UTC.
  static let now = Date(timeIntervalSince1970: 1_767_268_800)

  static func state(_ status: AlertActivityStatus, ackBy: String? = nil, silencedUntil: WireTimestamp? = nil,
                    resolvedAt: WireTimestamp? = nil, severity: String = "critical") -> AlertActivityState {
    AlertActivityState(status: .known(status), name: "ExampleHostDown", severity: severity,
                       target: TargetRef(id: "host-1.example.com", kind: .known(.host)),
                       startsAt: "2026-01-01T11:00:00.000Z", ackBy: ackBy, ackAt: nil, silencedUntil: silencedUntil,
                       resolvedAt: resolvedAt)
  }

  static func mirror(push: GlanceServerKey?, ack: Bool, for key: GlanceServerKey = server) -> GroupMirror {
    GroupMirror(servers: [], activeID: nil, pushServerID: push,
                writeHints: [key.description: DeviceWriteHint(ack: ack, silence: ack, denial: nil,
                                                              at: Date(timeIntervalSince1970: 0))],
                publishedAt: Date(timeIntervalSince1970: 0), debugTransport: nil)
  }

  // MARK: Ack gate

  struct GateCase: Sendable, CustomStringConvertible {
    let firing: Bool, fresh: Bool, pushMatches: Bool, ackAllowed: Bool
    var description: String { "firing=\(firing) fresh=\(fresh) push=\(pushMatches) ack=\(ackAllowed)" }
  }

  static let gateCases: [GateCase] = (0..<16).map {
    GateCase(firing: $0 & 1 != 0, fresh: $0 & 2 != 0, pushMatches: $0 & 4 != 0, ackAllowed: $0 & 8 != 0)
  }

  @Test(arguments: gateCases) func ackGateTruthTable(_ c: GateCase) {
    let state = Self.state(c.firing ? .firing : .acknowledged)
    let mirror = Self.mirror(push: c.pushMatches ? Self.server : Self.other, ack: c.ackAllowed)
    let offered = LiveActivityAckGate.isOffered(state: state, isStale: !c.fresh, attributes: Self.attributes,
                                                mirror: mirror)
    #expect(offered == (c.firing && c.fresh && c.pushMatches && c.ackAllowed))
  }

  @Test func ackGateFalseWithoutMirrorOrHint() {
    #expect(!LiveActivityAckGate.isOffered(state: Self.state(.firing), isStale: false, attributes: Self.attributes,
                                           mirror: nil))
    let noHint = Self.mirror(push: Self.server, ack: true, for: Self.other)
    #expect(!LiveActivityAckGate.isOffered(state: Self.state(.firing), isStale: false, attributes: Self.attributes,
                                           mirror: noHint))
    var malformed = Self.attributes
    malformed.server = "not-a-uuid"
    #expect(!LiveActivityAckGate.isOffered(state: Self.state(.firing), isStale: false, attributes: malformed,
                                           mirror: Self.mirror(push: Self.server, ack: true)))
  }

  @Test func ackGateTreatsUnknownStatusAsFiring() {
    var state = Self.state(.firing)
    state.status = .unknown("future-status")
    #expect(LiveActivityAckGate.isOffered(state: state, isStale: false, attributes: Self.attributes,
                                          mirror: Self.mirror(push: Self.server, ack: true)))
  }

  // MARK: Chips

  static func presentation(_ state: AlertActivityState, stale: Bool = false) -> AlertActivityPresentation {
    AlertActivityPresentation(state: state, isStale: stale, now: now, calendar: utc)
  }

  @Test(arguments: ["critical", "warning", "info", "other"]) func firingChipFollowsSeverity(_ severity: String) {
    let p = Self.presentation(Self.state(.firing, severity: severity))
    #expect(p.stateChip == StatusTables.alertState(state: .known(.firing), severity: severity))
    #expect(p.severity == StatusTables.alertSeverity(severity))
    #expect(p.detailLine == nil)
    #expect(!p.isResolved)
  }

  @Test func acknowledgedChip() {
    let p = Self.presentation(Self.state(.acknowledged, ackBy: "Example Operator"))
    #expect(p.stateChip.tone == .info)
    #expect(p.stateChip.symbol == LucideIcon.circleCheck.sfSymbol)
    #expect(String(localized: p.stateChip.label) == "Acknowledged")
    #expect(p.detailLine.map { String(localized: $0) } == "Acknowledged by Example Operator")
  }

  @Test func silencedChip() {
    let p = Self.presentation(Self.state(.silenced, silencedUntil: "2026-01-01T14:00:00.000Z"))
    #expect(p.stateChip.tone == StatusTables.alertState(state: .known(.silenced), severity: "critical").tone)
    #expect(p.stateChip.symbol == LucideIcon.bell.sfSymbol)
    #expect(String(localized: p.stateChip.label) == "Silenced")
    let line = p.detailLine.map { String(localized: $0) } ?? ""
    #expect(line.hasPrefix("Silenced until "))
    #expect(line.contains("2:00"))
  }

  @Test func resolvedChip() {
    let p = Self.presentation(Self.state(.resolved, resolvedAt: "2026-01-01T11:30:00.000Z"))
    #expect(p.stateChip.tone == .ok)
    #expect(p.stateChip.symbol == LucideIcon.circleCheck.sfSymbol)
    #expect(String(localized: p.stateChip.label) == "Resolved")
    #expect(p.isResolved)
    #expect((p.detailLine.map { String(localized: $0) } ?? "").hasPrefix("Resolved "))
  }

  @Test func unknownStatusUsesFiringChip() {
    var state = Self.state(.firing)
    state.status = .unknown("future-status")
    #expect(Self.presentation(state).stateChip == StatusTables.alertState(state: .known(.firing), severity: "critical"))
  }

  @Test(arguments: [AlertActivityStatus.firing, .acknowledged, .silenced, .resolved])
  func staleOverlayIsInAddition(_ status: AlertActivityStatus) {
    let fresh = Self.presentation(Self.state(status))
    let stale = Self.presentation(Self.state(status), stale: true)
    #expect(fresh.staleChip == nil)
    #expect(stale.stateChip == fresh.stateChip)
    #expect(stale.isStale)
    #expect(stale.staleChip?.tone == .pending)
    #expect(stale.staleChip?.symbol == LucideIcon.clock.sfSymbol)
    #expect(stale.staleChip.map { String(localized: $0.label) } == "Not current")
  }

  @Test func timesAddDateWhenNotToday() {
    let today = Date(timeIntervalSince1970: 1_767_276_000) // 14:00 the same day
    let yesterday = Date(timeIntervalSince1970: 1_767_168_000) // 2025-12-31 08:00
    let sameDay = AlertActivityPresentation.time(today, now: Self.now, calendar: Self.utc)
    let otherDay = AlertActivityPresentation.time(yesterday, now: Self.now, calendar: Self.utc)
    #expect(!sameDay.contains("Dec") && !sameDay.contains("Jan"))
    #expect(otherDay.contains("Dec"))
  }

  @Test func firingSinceParsesStartsAt() {
    #expect(Self.presentation(Self.state(.firing)).firingSince == "2026-01-01T11:00:00.000Z".date)
    var state = Self.state(.firing)
    state.startsAt = "garbage"
    #expect(Self.presentation(state).firingSince == nil)
  }

  // MARK: Accessibility

  @Test func accessibilityLabelNamesEverything() {
    let p = Self.presentation(Self.state(.acknowledged, ackBy: "Example Operator"))
    let label = String(localized: p.accessibilityLabel)
    #expect(label.hasPrefix("ExampleHostDown, host-1.example.com, Critical, Acknowledged"))
    #expect(label.contains("Acknowledged by Example Operator"))
    #expect(label.contains("firing since"))
    #expect(!label.contains("Not current"))
    #expect(!label.contains("15 minutes"))
  }

  @Test func accessibilityLabelIncludesStalenessWhenStale() {
    let label = String(localized: Self.presentation(Self.state(.firing), stale: true).accessibilityLabel)
    #expect(label.contains("Not current"))
    #expect(label.contains("Not updated in the last 15 minutes"))
  }

  // MARK: Attributes

  @Test func detailURLForValidServer() throws {
    #expect(Self.attributes.serverKey == Self.server)
    #expect(Self.attributes.server == Self.server.description)
    let url = try #require(Self.attributes.detailURL)
    #expect(url == GlanceRoute.alert(fingerprint: Self.fingerprint, server: Self.server).url)
    #expect(url.absoluteString.hasSuffix("via=glance"))
  }

  @Test func detailURLNilForMalformedServer() {
    var attributes = Self.attributes
    attributes.server = "not-a-uuid"
    #expect(attributes.serverKey == nil)
    #expect(attributes.detailURL == nil)
  }
}
