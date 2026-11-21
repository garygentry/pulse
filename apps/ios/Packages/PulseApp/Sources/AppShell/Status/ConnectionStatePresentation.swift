import ConnectionStore
import Foundation
import PulseKit

extension ConnectionState {
  /// The status shown for this state wherever it appears: the chrome, Home, Diagnostics, and the active row of the
  /// server list. It is always tone + symbol + text, and the text names the side to update for `.incompatible`.
  /// Variant `.soft`.
  public var presentation: StatusPresentation {
    switch self {
    case .loading(let serverStarting):
      StatusPresentation(tone: .pending,
                         label: serverStarting ? ShellStrings.stateStarting : ShellStrings.stateConnecting,
                         symbol: "hourglass")
    case .live:
      StatusPresentation(tone: .ok, label: ShellStrings.stateLive, symbol: "checkmark.circle")
    case .stale:
      StatusPresentation(tone: .warn, label: ShellStrings.stateStale, symbol: "clock")
    case .unreachable:
      StatusPresentation(tone: .danger, label: ShellStrings.stateUnreachable, symbol: "xmark.circle")
    case .certificateNotTrusted:
      StatusPresentation(tone: .danger, label: ShellStrings.stateCertificate, symbol: "exclamationmark.octagon")
    case .serverUnhealthy:
      StatusPresentation(tone: .danger, label: ShellStrings.stateUnhealthy, symbol: "exclamationmark.triangle")
    case .incompatible(.updateApp):
      StatusPresentation(tone: .neutral, label: ShellStrings.stateIncompatibleUpdateApp, symbol: "arrow.up.circle")
    case .incompatible(.updateServer):
      StatusPresentation(tone: .neutral, label: ShellStrings.stateIncompatibleUpdateServer, symbol: "arrow.up.circle")
    }
  }
}

/// The title, message and status of one non-live state. Internal to AppShell; built only from `ShellStrings`.
struct StateMessage: Sendable, Hashable {
  /// Identifies the state for announcements. Changes of `lastHeard` alone do not change it.
  enum Kind: Sendable, Hashable { case stale, unreachable, certificate, unhealthy, incompatible, starting }

  let kind: Kind
  let presentation: StatusPresentation
  let title: LocalizedStringResource
  let message: LocalizedStringResource
  /// Whether Retry is offered. `false` for `.starting`, which retries automatically and needs no action.
  let offersRetry: Bool

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.kind == rhs.kind && lhs.presentation == rhs.presentation && lhs.title == rhs.title
      && lhs.message == rhs.message && lhs.offersRetry == rhs.offersRetry
  }

  // `LocalizedStringResource` is not `Hashable`; hash the resources by key.
  func hash(into hasher: inout Hasher) {
    hasher.combine(kind)
    hasher.combine(presentation)
    hasher.combine(title.key)
    hasher.combine(message.key)
    hasher.combine(offersRetry)
  }
}

extension ConnectionState {
  /// The banner text for this state, or `nil` for `.live` and `.loading(serverStarting: false)`.
  /// `.loading(serverStarting: true)` has a message, used by `StateView`. The banner hides loading.
  var message: StateMessage? {
    switch self {
    case .live, .loading(serverStarting: false):
      nil
    case .loading(serverStarting: true):
      StateMessage(kind: .starting, presentation: presentation, title: ShellStrings.startingTitle,
                   message: ShellStrings.startingMessage, offersRetry: false)
    case .stale:
      StateMessage(kind: .stale, presentation: presentation, title: ShellStrings.staleTitle,
                   message: ShellStrings.staleMessage, offersRetry: true)
    case .unreachable:
      StateMessage(kind: .unreachable, presentation: presentation, title: ShellStrings.unreachableTitle,
                   message: ShellStrings.unreachableMessage, offersRetry: true)
    case .certificateNotTrusted:
      StateMessage(kind: .certificate, presentation: presentation, title: ShellStrings.certificateTitle,
                   message: ShellStrings.certificateMessage, offersRetry: true)
    case .serverUnhealthy(let reason):
      StateMessage(kind: .unhealthy, presentation: presentation, title: ShellStrings.unhealthyTitle,
                   message: ShellStrings.unhealthyMessage(reason), offersRetry: true)
    case .incompatible(let side):
      StateMessage(kind: .incompatible, presentation: presentation, title: ShellStrings.incompatibleTitle,
                   message: side == .updateApp ? ShellStrings.incompatibleUpdateApp
                                               : ShellStrings.incompatibleUpdateServer,
                   offersRetry: true)
    }
  }
}

extension PulseError {
  /// The text `StateView.error` shows. It reuses the connection-state wording, so a screen's read failure reads the
  /// same as the banner. It returns `nil` only for `.cancelled`, which is never surfaced.
  var stateMessage: StateMessage? {
    switch self {
    case .cancelled:
      return nil
    case .unreachable, .timeout:
      return ConnectionState.unreachable.message
    case .certificateUntrusted:
      return ConnectionState.certificateNotTrusted.message
    case .nonPulse:
      return ConnectionState.serverUnhealthy(reason: .nonPulse).message
    case .notReady:
      return ConnectionState.loading(serverStarting: true).message
    case .server(_, let code, let message, _):
      return ConnectionState.serverUnhealthy(reason: .api(code: code.rawValue, message: message)).message
    case .bundle(let kind, let message):
      return ConnectionState.serverUnhealthy(reason: .bundle(kind: kind.rawValue, message: message)).message
    case .decoding:
      return ConnectionState.serverUnhealthy(reason: .decoding).message
    case .incompatible(let compatibility):
      if let side = compatibility.sideToUpdate { return ConnectionState.incompatible(side).message }
      assertionFailure("PulseError.incompatible(.compatible) is never raised")
      return StateMessage(kind: .unhealthy,
                          presentation: ConnectionState.serverUnhealthy(reason: .decoding).presentation,
                          title: ShellStrings.errorTitle, message: ShellStrings.unhealthyAPINoDetail,
                          offersRetry: true)
    }
  }
}
