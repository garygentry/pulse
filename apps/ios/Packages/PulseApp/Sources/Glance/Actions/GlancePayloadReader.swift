import Foundation
import PulseKit

/// Decodes `pulse.alert` from a delivered payload. Pure; never traps.
enum GlancePayloadReader {
  /// `PushPayload.pulse?.alert` decoded from the JSON copy with a plain `JSONDecoder`; nil on any failure.
  ///
  /// `PushAlertInfo` reads `scope` tolerantly (a malformed scope decodes as nil, so a notification is never lost).
  /// An action must not quietly lose the scope, so a present `scope` that does not decode as `{name, value}`
  /// strings fails the whole read here.
  static func alertInfo(_ json: Data?) -> PushAlertInfo? {
    guard let json else { return nil }
    let decoder = JSONDecoder()
    guard let payload = try? decoder.decode(PushPayload.self, from: json),
          let alert = payload.pulse?.alert,
          (try? decoder.decode(StrictScope.self, from: json)) != nil
    else { return nil }
    return alert
  }

  /// `pulse.alert.scope`, decoded without tolerance: present and malformed throws.
  private struct StrictScope: Decodable {
    struct Pulse: Decodable { let alert: Alert? }
    struct Alert: Decodable { let scope: [SilenceMatcherInput]? }
    let pulse: Pulse?
  }
}
