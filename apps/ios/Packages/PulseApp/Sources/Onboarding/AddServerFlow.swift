import OSLog
import PulseKit

/// The production reporter for a misused `LinkParameterBroker.claim`: traps in Debug, then (in Release only) logs
/// `link.claim-misuse` at `.fault`. Lives outside the broker so the broker file stays logger-free.
/// `message` carries the parameter name and the reason, never a value.
@MainActor
func reportBrokerMisuse(_ message: String) {
  assertionFailure("LinkParameterBroker.claim misuse: \(message)")
  Logger.pulse(.onboarding).fault("link.claim-misuse \(message, privacy: .public)")
}
