import Foundation
import PulseKit

/// One operator write.
public enum AlertWrite: Sendable, Equatable {
  case ack(note: String?)
  case removeAck
  case silence(matchers: [SilenceMatcherInput], endsAt: Date, rationale: String)
  case expireSilence(id: String, reason: String?)

  /// The in-flight key kind; one write per (server, fingerprint, kind) at a time.
  public var kind: AlertWriteKind {
    switch self {
    case .ack: .ack
    case .removeAck: .removeAck
    case .silence: .silence
    case .expireSilence: .expireSilence
    }
  }
}

/// The kind of an `AlertWrite`, without its payload.
public enum AlertWriteKind: String, Sendable, Hashable, Codable { case ack, removeAck, silence, expireSilence }

/// Where a write came from (copy and diagnostics only).
public enum WriteOrigin: String, Sendable, Codable { case detail, notificationAction, liveActivity }

/// A refusal: server reason, or one observed only by the client.
public enum WriteRefusal: Sendable, Equatable {
  case server(MutationRefusalReason)
  /// 403 `cross-origin`: `X-Pulse-Device` did not reach Pulse.
  case crossOrigin
  /// 401/403 with no Pulse envelope.
  case proxy
}

/// A write that reached Pulse and failed, or a refusal with no user-actionable cause.
public enum MutationFailureReason: Sendable, Equatable {
  case alertNotFiring, silenceGone, conflict, invalidRequest, server
}

/// Why the app did not send.
public enum NotPermittedReason: Sendable, Equatable {
  /// No device credential for this server.
  case noDevice
  /// Push is off, or the action came from a former push server.
  case pushOff
  /// The server is not the push server.
  case notPushServer
  /// The hint says this write is unavailable.
  case unavailable(WriteDenial)
}

/// The alert as re-read after a write.
public struct AlertSnapshotAfterWrite: Sendable, Equatable {
  /// Nil when the alert is no longer active.
  public var alert: ActiveAlert?
  /// The active silences affecting the alert, for "Silenced until {time}".
  public var silences: [ActiveSilence]
  /// When the re-read completed.
  public var readAt: Date

  public init(alert: ActiveAlert?, silences: [ActiveSilence], readAt: Date) {
    self.alert = alert
    self.silences = silences
    self.readAt = readAt
  }
}

/// The result of one write attempt.
public enum WriteOutcome: Sendable, Equatable {
  case applied(AlertSnapshotAfterWrite?)
  case alreadyInFlight
  case timedOut
  case unreachable
  case refused(WriteRefusal)
  case notPermitted(NotPermittedReason)
  case failed(MutationFailureReason)
  /// Local validation failed; nothing sent. The payload is a `MutationValidator.Rule`.
  case invalid(MutationValidator.Rule)

  /// Map a thrown `PulseError`. No `default`: a new `PulseError` case is a compile error.
  public init(_ error: PulseError) {
    switch error {
    case .timeout, .cancelled:
      self = .timedOut
    case .unreachable, .certificateUntrusted:
      self = .unreachable
    case .nonPulse(.unauthorized), .nonPulse(.redirect):
      self = .refused(.proxy)
    case .nonPulse(.notJSON):
      self = .failed(.server)
    case .server:
      self = Self.mapping(reason: MutationRefusalReason(error) ?? .internal)
    case .notReady, .bundle, .decoding, .incompatible:
      self = .failed(.server)
    }
  }

  /// Map a server refusal reason. Exhaustive over `MutationRefusalReason` with no `default`; an unknown wire value has
  /// already resolved to `.internal`.
  public static func mapping(reason: MutationRefusalReason) -> WriteOutcome {
    switch reason {
    case .deviceUnauthorized, .untrustedIdentity, .capabilityFalse, .writePathDegraded:
      return .refused(.server(reason))
    case .crossOrigin:
      return .refused(.crossOrigin)
    case .alertNotFiring:
      return .failed(.alertNotFiring)
    case .silenceGone:
      return .failed(.silenceGone)
    case .idempotencyConflict:
      return .failed(.conflict)
    case .invalidBody, .missingIdempotencyKey, .bodyTooLarge:
      return .failed(.invalidRequest)
    case .auditUnavailable, .writeFailed, .internal,
      .upstreamTimeout, .upstreamTransport, .upstreamUpstreamStatus, .upstreamMalformedJSON,
      .upstreamInvalidShape, .upstreamIncompatible, .upstreamOverflow, .upstreamDisabled:
      return .failed(.server)
    case .clientNotPermitted, .entityNotFound, .staleProposal:
      return .failed(.server)
    }
  }

  /// The write-hint effect of this outcome: a refusal turns writes off with its denial until the next handshake.
  public var hintEffect: WriteDenial? {
    switch self {
    case .refused(.server(let reason)): .refused(reason)
    case .refused(.crossOrigin): .crossOrigin
    case .refused(.proxy): .proxyRefused
    case .applied, .alreadyInFlight, .timedOut, .unreachable, .notPermitted, .failed, .invalid: nil
    }
  }
}

/// Copy keys for write results.
public enum WriteOutcomeCopyKey: String, CaseIterable, Sendable {
  case applied, alreadyInFlight, timedOut, unreachable
  case refusedDeviceUnauthorized, refusedUntrustedIdentity, refusedUnavailable, refusedCrossOrigin, refusedProxy
  case failedAlertNotFiring, failedSilenceGone, failedConflict, failedInvalidRequest, failedServer
  case invalid, notPermittedPairing, notPermittedUnavailable
}

extension WriteOutcome {
  /// Total map; no `default`. Any other server refusal is `refusedUnavailable`; a pairing problem is
  /// `notPermittedPairing`, and a hint denial is `notPermittedUnavailable` so it is never shown as a pairing problem.
  public var copyKey: WriteOutcomeCopyKey {
    switch self {
    case .applied: .applied
    case .alreadyInFlight: .alreadyInFlight
    case .timedOut: .timedOut
    case .unreachable: .unreachable
    case .refused(.server(.deviceUnauthorized)): .refusedDeviceUnauthorized
    case .refused(.server(.untrustedIdentity)): .refusedUntrustedIdentity
    case .refused(.server): .refusedUnavailable
    case .refused(.crossOrigin): .refusedCrossOrigin
    case .refused(.proxy): .refusedProxy
    case .failed(.alertNotFiring): .failedAlertNotFiring
    case .failed(.silenceGone): .failedSilenceGone
    case .failed(.conflict): .failedConflict
    case .failed(.invalidRequest): .failedInvalidRequest
    case .failed(.server): .failedServer
    case .invalid: .invalid
    case .notPermitted(.noDevice), .notPermitted(.pushOff), .notPermitted(.notPushServer): .notPermittedPairing
    case .notPermitted(.unavailable): .notPermittedUnavailable
    }
  }

  /// True for every case except `.applied` and `.alreadyInFlight`: the caller must surface it (inline or notice).
  public var mustBeReported: Bool {
    switch self {
    case .applied, .alreadyInFlight: false
    case .timedOut, .unreachable, .refused, .notPermitted, .failed, .invalid: true
    }
  }
}
