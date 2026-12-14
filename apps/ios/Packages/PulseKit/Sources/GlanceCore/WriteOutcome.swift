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
