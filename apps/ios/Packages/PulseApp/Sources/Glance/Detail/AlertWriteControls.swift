import Foundation
import GlanceCore
import PulseKit
import StatusUI // `Tone`

/// The rendered text, tone and symbol for a failed write or a write denial. Detail shows all three; notices and
/// diagnostics reuse `text`. Every switch is exhaustive with no `default`, so a new outcome, refusal reason or denial
/// code is a compile error until it has copy.
public enum WriteOutcomeText {
  /// One rendered failure or denial line.
  public struct Line: Sendable, Equatable {
    /// The user-facing message, with the server nickname filled in.
    public let text: String
    /// The StatusUI tone (`.ok`/`.warn`/`.danger`/`.info`/`.neutral`).
    public let tone: Tone
    /// The SF Symbol name.
    public let symbol: String

    /// Creates a line.
    public init(text: String, tone: Tone, symbol: String) {
      self.text = text
      self.tone = tone
      self.symbol = symbol
    }
  }

  /// The failure line for `outcome`; nil exactly for `.applied` and `.alreadyInFlight`.
  /// `server` is the server nickname; nil renders it as "the server".
  public static func failureText(_ outcome: WriteOutcome, server: String?) -> Line? {
    let name = serverName(server)
    switch outcome {
    case .applied, .alreadyInFlight:
      return nil
    case .timedOut:
      return line(GlanceStrings.outcomeTimedOut, .warn, "clock.badge.exclamationmark")
    case .unreachable:
      return line(GlanceStrings.outcomeUnreachable(name), .danger, "wifi.exclamationmark")
    case .refused(let refusal):
      return refusedLine(refusal, name: name)
    case .failed(let reason):
      return failedLine(reason)
    case .invalid(let rule):
      return line(GlanceStrings.validation(rule), .warn, "exclamationmark.triangle")
    case .notPermitted(.noDevice), .notPermitted(.pushOff), .notPermitted(.notPushServer):
      return line(GlanceStrings.outcomeNeedsPairing, .neutral, "lock")
    case .notPermitted(.unavailable(let denial)):
      return Line(text: denialText(denial, server: server).text, tone: .neutral, symbol: "lock")
    }
  }

  /// The line for a write denial. `server` as for `failureText`. Tone `.neutral` and symbol `lock`, unless the
  /// matching outcome row (cross-origin, proxy refusal, a refused reason) gives its own.
  public static func denialText(_ denial: WriteDenial, server: String?) -> Line {
    let name = serverName(server)
    switch denial {
    case .server(let code):
      return serverDenialLine(code.resolved(fallback: .contractFallback), name: name)
    case .credentialNotReceived:
      return line(GlanceStrings.denialCredentialNotReceived(name), .neutral, "lock")
    case .crossOrigin:
      return refusedLine(.crossOrigin, name: name)
    case .proxyRefused:
      return refusedLine(.proxy, name: name)
    case .unsupported:
      return line(GlanceStrings.denialUnsupported(name), .neutral, "lock")
    case .notPushServer:
      return line(GlanceStrings.detailNotPushServerFootnote, .neutral, "lock")
    case .refused(let reason):
      return outcomeLine(WriteOutcome.mapping(reason: reason), name: name)
    }
  }

  // MARK: Rows

  private static func refusedLine(_ refusal: WriteRefusal, name: String) -> Line {
    switch refusal {
    case .server(.deviceUnauthorized):
      line(GlanceStrings.outcomeDeviceUnauthorized(name), .danger, "xmark.shield")
    case .server(.untrustedIdentity):
      line(GlanceStrings.outcomeUntrustedIdentity(name), .danger, "person.crop.circle.badge.xmark")
    case .server(.capabilityFalse), .server(.writePathDegraded):
      line(GlanceStrings.outcomeWritesUnavailable(name), .warn, "lock")
    case .server:
      line(GlanceStrings.outcomeServerError, .danger, "exclamationmark.octagon")
    case .crossOrigin:
      line(GlanceStrings.outcomeCrossOrigin(name), .danger, "xmark.shield")
    case .proxy:
      line(GlanceStrings.outcomeProxyRefused(name), .danger, "xmark.shield")
    }
  }

  private static func failedLine(_ reason: MutationFailureReason) -> Line {
    switch reason {
    case .alertNotFiring: line(GlanceStrings.outcomeAlertNotFiring, .neutral, "minus.circle")
    case .silenceGone: line(GlanceStrings.outcomeSilenceGone, .neutral, "minus.circle")
    case .conflict: line(GlanceStrings.outcomeConflict, .warn, "exclamationmark.triangle")
    case .invalidRequest: line(GlanceStrings.outcomeInvalidRequest, .danger, "exclamationmark.octagon")
    case .server: line(GlanceStrings.outcomeServerError, .danger, "exclamationmark.octagon")
    }
  }

  private static func serverDenialLine(_ code: DeviceWriteDenialCode, name: String) -> Line {
    switch code {
    case .deviceUnrecognised: line(GlanceStrings.denialDeviceUnrecognised(name), .neutral, "lock")
    case .authModeNone: line(GlanceStrings.denialAuthModeNone(name), .neutral, "lock")
    case .noTrustedIdentity: line(GlanceStrings.denialNoTrustedIdentity(name), .neutral, "lock")
    case .pushInactive: line(GlanceStrings.denialPushInactive(name), .neutral, "lock")
    case .writePathDegraded, .capabilityFalse: line(GlanceStrings.denialWritesUnavailable(name), .neutral, "lock")
    }
  }

  /// The failure line of an outcome a server refusal maps to; a mapped reason is never applied or in flight.
  private static func outcomeLine(_ outcome: WriteOutcome, name: String) -> Line {
    failureText(outcome, server: name) ?? line(GlanceStrings.outcomeServerError, .danger, "exclamationmark.octagon")
  }

  // MARK: Helpers

  private static func serverName(_ server: String?) -> String {
    guard let server, !server.isEmpty else { return String(localized: GlanceStrings.writeServerFallback) }
    return server
  }

  private static func line(_ text: LocalizedStringResource, _ tone: Tone, _ symbol: String) -> Line {
    Line(text: String(localized: text), tone: tone, symbol: symbol)
  }
}
