import Foundation
import GlanceCore
import PulseKit
import PulseTestSupport
import StatusUI
import Testing
@testable import Glance

/// Every write outcome and denial has copy, a tone and a symbol. The enums carry payloads and are not `CaseIterable`,
/// so each type has a test-local exemplar list whose completeness an exhaustive `switch` (no `default`) enforces: a
/// new case fails to compile here until it has a shape, and the shape test fails until it has an exemplar.
@Suite struct WriteOutcomeTextTests {
  // MARK: Exemplars

  enum OutcomeShape: CaseIterable {
    case applied, alreadyInFlight, timedOut, unreachable
    case refusedServer, refusedCrossOrigin, refusedProxy
    case notPermittedNoDevice, notPermittedPushOff, notPermittedNotPushServer, notPermittedUnavailable
    case failedAlertNotFiring, failedSilenceGone, failedConflict, failedInvalidRequest, failedServer
    case failedHandler, failedUpstreamTimeout
    case invalid
  }

  static func shape(of outcome: WriteOutcome) -> OutcomeShape {
    switch outcome {
    case .applied: .applied
    case .alreadyInFlight: .alreadyInFlight
    case .timedOut: .timedOut
    case .unreachable: .unreachable
    case .refused(let refusal):
      switch refusal {
      case .server: .refusedServer
      case .crossOrigin: .refusedCrossOrigin
      case .proxy: .refusedProxy
      }
    case .notPermitted(let reason):
      switch reason {
      case .noDevice: .notPermittedNoDevice
      case .pushOff: .notPermittedPushOff
      case .notPushServer: .notPermittedNotPushServer
      case .unavailable: .notPermittedUnavailable
      }
    case .failed(let reason):
      switch reason {
      case .alertNotFiring: .failedAlertNotFiring
      case .silenceGone: .failedSilenceGone
      case .conflict: .failedConflict
      case .invalidRequest: .failedInvalidRequest
      case .server: .failedServer
      case .handler: .failedHandler
      case .upstreamTimeout: .failedUpstreamTimeout
      }
    case .invalid: .invalid
    }
  }

  enum DenialShape: CaseIterable {
    case server, credentialNotReceived, crossOrigin, proxyRefused, unsupported, notPushServer, refused
  }

  static func shape(of denial: WriteDenial) -> DenialShape {
    switch denial {
    case .server: .server
    case .credentialNotReceived: .credentialNotReceived
    case .crossOrigin: .crossOrigin
    case .proxyRefused: .proxyRefused
    case .unsupported: .unsupported
    case .notPushServer: .notPushServer
    case .refused: .refused
    }
  }

  /// One exemplar per denial case; nested `DeviceWriteDenialCode` and `MutationRefusalReason` give one per inner case.
  static let denialExemplars: [WriteDenial] =
    DeviceWriteDenialCode.allCases.map { .server(.known($0)) }
    + [.server(.unknown("future-denial")), .credentialNotReceived, .crossOrigin, .proxyRefused, .unsupported,
       .notPushServer]
    + MutationRefusalReason.allCases.map { .refused($0) }

  static let snapshot = AlertSnapshotAfterWrite(alert: nil, silences: [], readAt: Date(timeIntervalSince1970: 0))

  /// One exemplar per outcome case; nested `WriteRefusal`, `MutationRefusalReason`, `MutationValidator.Rule` and the
  /// denials give one per inner case.
  static let outcomeExemplars: [WriteOutcome] =
    [.applied(nil), .applied(snapshot), .alreadyInFlight, .timedOut, .unreachable]
    + MutationRefusalReason.allCases.map { .refused(.server($0)) }
    + [.refused(.crossOrigin), .refused(.proxy)]
    + [.notPermitted(.noDevice), .notPermitted(.pushOff), .notPermitted(.notPushServer)]
    + denialExemplars.map { .notPermitted(.unavailable($0)) }
    + [.failed(.alertNotFiring), .failed(.silenceGone), .failed(.conflict), .failed(.invalidRequest), .failed(.server),
       .failed(.handler), .failed(.upstreamTimeout)]
    + MutationValidator.Rule.allCases.map { .invalid($0) }

  static func isWellFormed(_ line: WriteOutcomeText.Line) -> Bool {
    !line.text.isEmpty && !line.symbol.isEmpty && !line.text.contains("%@") && !line.text.contains("{server}")
  }

  // MARK: Completeness

  @Test func exemplarsCoverEveryCase() {
    #expect(Set(Self.outcomeExemplars.map(Self.shape(of:))) == Set(OutcomeShape.allCases))
    #expect(Set(Self.denialExemplars.map(Self.shape(of:))) == Set(DenialShape.allCases))
  }

  @Test(arguments: outcomeExemplars)
  func everyWriteOutcomeHasTextToneSymbol(_ outcome: WriteOutcome) throws {
    if [.applied, .alreadyInFlight].contains(Self.shape(of: outcome)) {
      #expect(WriteOutcomeText.failureText(outcome, server: "Lab") == nil)
    } else {
      let line = try #require(WriteOutcomeText.failureText(outcome, server: "Lab"))
      #expect(Self.isWellFormed(line), "\(outcome): \(line)")
    }
  }

  @Test(arguments: denialExemplars)
  func everyWriteDenialHasTextToneSymbol(_ denial: WriteDenial) {
    let line = WriteOutcomeText.denialText(denial, server: "Lab")
    #expect(Self.isWellFormed(line), "\(denial): \(line)")
  }

  @Test func failureTextNilExactlyForAppliedAndAlreadyInFlight() {
    for outcome in Self.outcomeExemplars {
      let silent = [.applied, .alreadyInFlight].contains(Self.shape(of: outcome))
      #expect((WriteOutcomeText.failureText(outcome, server: nil) == nil) == silent, "\(outcome)")
    }
  }

  @Test func nilServerRendersTheServer() {
    #expect(WriteOutcomeText.failureText(.unreachable, server: nil)?.text == "Couldn't reach the server")
    #expect(WriteOutcomeText.failureText(.unreachable, server: "")?.text == "Couldn't reach the server")
    #expect(WriteOutcomeText.failureText(.unreachable, server: "Lab")?.text == "Couldn't reach Lab")
    #expect(WriteOutcomeText.denialText(.unsupported, server: nil).text
      == "the server doesn't support writes from iPhone")
  }

  @Test func everyValidationRuleHasCopy() {
    let texts = MutationValidator.Rule.allCases.map { String(localized: GlanceStrings.validation($0)) }
    #expect(texts.allSatisfy { !$0.isEmpty })
    #expect(Set(texts).count == texts.count, "validation messages must be distinct")
    #expect(String(localized: GlanceStrings.validation(.rationaleTooShort)) == "Reason must be at least 10 characters")
    #expect(String(localized: GlanceStrings.validation(.endsAtTooFar)) == "A silence can last at most 7 days")
    let line = WriteOutcomeText.failureText(.invalid(.matchersCount), server: nil)
    #expect(line == .init(text: "Use 1–24 matchers", tone: .warn, symbol: "exclamationmark.triangle"))
  }

  // MARK: Pinned rows

  @Test func pinnedRows() {
    typealias Line = WriteOutcomeText.Line
    #expect(WriteOutcomeText.failureText(.timedOut, server: "Lab")
      == Line(text: "Didn't hear back. It may have been applied — check the alert.", tone: .warn,
              symbol: "clock.badge.exclamationmark"))
    #expect(WriteOutcomeText.failureText(.unreachable, server: "Lab")
      == Line(text: "Couldn't reach Lab", tone: .danger, symbol: "wifi.exclamationmark"))
    #expect(WriteOutcomeText.failureText(.refused(.server(.deviceUnauthorized)), server: "Lab")
      == Line(text: "This iPhone is no longer paired with Lab", tone: .danger, symbol: "xmark.shield"))
    #expect(WriteOutcomeText.failureText(.refused(.crossOrigin), server: "Lab")
      == Line(text: "Lab didn't receive this iPhone's pairing — the proxy may not forward X-Pulse-Device",
              tone: .danger, symbol: "xmark.shield"))
    #expect(WriteOutcomeText.failureText(.notPermitted(.pushOff), server: "Lab")
      == Line(text: "Writes need notifications paired with this server", tone: .neutral, symbol: "lock"))
    #expect(WriteOutcomeText.denialText(.credentialNotReceived, server: "Lab")
      == Line(text: "Lab didn't receive this iPhone's pairing; check that the proxy forwards X-Pulse-Device",
              tone: .neutral, symbol: "lock"))
    #expect(WriteOutcomeText.failureText(.refused(.server(.writePathDegraded)), server: "Lab")
      == Line(text: "Writes are unavailable on Lab right now", tone: .warn, symbol: "lock"))
    #expect(WriteOutcomeText.failureText(.refused(.server(.auditUnavailable)), server: "Lab")
      == Line(text: "Server error", tone: .danger, symbol: "exclamationmark.octagon"))
    #expect(WriteOutcomeText.denialText(.crossOrigin, server: "Lab")
      == WriteOutcomeText.failureText(.refused(.crossOrigin), server: "Lab"))
    #expect(WriteOutcomeText.denialText(.proxyRefused, server: "Lab")
      == WriteOutcomeText.failureText(.refused(.proxy), server: "Lab"))
    #expect(WriteOutcomeText.denialText(.refused(.untrustedIdentity), server: "Lab")
      == WriteOutcomeText.failureText(.refused(.server(.untrustedIdentity)), server: "Lab"))
    #expect(WriteOutcomeText.denialText(.notPushServer, server: "Lab").text
      == "Acknowledge and silence are available on the server notifications are paired with.")
    #expect(WriteOutcomeText.denialText(.server(.unknown("future-denial")), server: "Lab")
      == WriteOutcomeText.denialText(.server(.known(.writePathDegraded)), server: "Lab"))
  }

  // MARK: Source scan

  static func slice(_ text: String, from marker: String) throws -> Substring {
    let start = try #require(text.range(of: marker), "marker not found: \(marker)")
    return text[start.lowerBound...]
  }

  @Test func noDefaultInSourceSwitches() throws {
    let controls = try SourceTree.read("Packages/PulseApp/Sources/Glance/Detail/AlertWriteControls.swift")
    let outcomeText = try Self.slice(controls, from: "public enum WriteOutcomeText")
    #expect(outcomeText.contains("switch"), "scan reached no switch")
    #expect(!outcomeText.contains("default:"), "WriteOutcomeText has a default arm")
    let strings = try SourceTree.read("Packages/PulseApp/Sources/Glance/Strings/GlanceStrings.swift")
    let validation = try Self.slice(strings, from: "static func validation(")
    #expect(validation.contains("switch rule"), "scan reached no switch")
    #expect(!validation.contains("default:"), "GlanceStrings.validation has a default arm")
  }

  @Test func upstreamTimeoutSaysToCheckTheAlertFirst() {
    let line = WriteOutcomeText.failureText(.failed(.upstreamTimeout), server: "Lab")
    #expect(line?.text
      == "Alertmanager didn't answer in time. It may have been applied — check the alert before trying again.")
    #expect(line?.tone == .warn)
  }
}
