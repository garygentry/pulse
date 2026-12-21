#if DEBUG
import Foundation
import PulseKit

/// Reads `push-payload` fixtures from the contract directory and turns one into a local-notification description.
/// Debug only. Used by the launch injection and the debug notify link.
public struct DebugPushFixtures: Sendable {
  /// The process environment variable naming the contract directory.
  public static let environmentKey = "PULSE_CONTRACT_DIR"
  /// The `index.json` operation and kind of a push payload fixture.
  static let payloadOperation = "push-payload"
  static let payloadKind = "payload"
  /// The `index.json` operation of a Live Activity payload fixture (same kind).
  static let liveActivityOperation = "push-live-activity"
  /// The index scenario the synthesized scenarios are built from.
  static let synthesisSource = "firing-critical"

  /// The contract directory: `PULSE_CONTRACT_DIR` from the process environment. There is no walk-up fallback: the
  /// app bundle is not inside the source tree. The UI-test launcher forwards the variable.
  public let root: URL

  /// `nil` when the variable is unset or empty, or `<root>/index.json` does not exist.
  public init?(environment: [String: String] = ProcessInfo.processInfo.environment) {
    guard let raw = environment[Self.environmentKey], !raw.isEmpty else { return nil }
    let root = URL(fileURLWithPath: raw, isDirectory: true).standardizedFileURL
    guard FileManager.default.fileExists(atPath: root.appending(path: "index.json").path) else { return nil }
    self.root = root
  }

  /// The Debug-only scenarios built in code from a copy of `firing-critical`. They are not in `index.json`, and the
  /// `debug-` prefix keeps them from colliding with an index scenario.
  /// - `debug-undecodable`: the `pulse` member removed, `aps.alert` kept.
  /// - `debug-invalid-fingerprint`: `pulse.target.fingerprint = "XYZ"` (fails the fingerprint pattern).
  public static let synthesizedScenarios: Set<String> = [undecodable, invalidFingerprint]
  static let undecodable = "debug-undecodable"
  static let invalidFingerprint = "debug-invalid-fingerprint"

  /// Every `index.json` entry with `operation == "push-payload"` and `kind == "payload"`: scenario → relative path,
  /// plus each of `synthesizedScenarios` → `firing-critical`'s relative path (its source).
  /// - Throws: `DebugPushFixtureError.indexUnreadable` when the index cannot be read or decoded.
  public func payloadScenarios() throws(DebugPushFixtureError) -> [String: String] {
    var scenarios = try indexScenarios(operation: Self.payloadOperation)
    if let source = scenarios[Self.synthesisSource] {
      for scenario in Self.synthesizedScenarios { scenarios[scenario] = source }
    }
    return scenarios
  }

  /// Every `index.json` entry with `operation == "push-live-activity"` and `kind == "payload"`: scenario → relative
  /// path. No synthesized scenarios.
  /// - Throws: `DebugPushFixtureError.indexUnreadable` when the index cannot be read or decoded.
  public func liveActivityScenarios() throws(DebugPushFixtureError) -> [String: String] {
    try indexScenarios(operation: Self.liveActivityOperation)
  }

  /// The raw bytes of the Live Activity payload fixture `scenario` (an APNs `liveactivity` body).
  /// - Throws: `.unknownScenario` when the index has no such payload; `.fixtureUnreadable` when the file is missing;
  ///   `.indexUnreadable`.
  public func liveActivityPayload(for scenario: String) throws(DebugPushFixtureError) -> Data {
    guard let path = try liveActivityScenarios()[scenario] else { throw .unknownScenario(scenario) }
    guard let data = try? Data(contentsOf: root.appending(path: path)) else { throw .fixtureUnreadable(path: path) }
    return data
  }

  /// The index walk shared by the payload lookups: scenario → path for `operation` with kind `payload`.
  private func indexScenarios(operation: String) throws(DebugPushFixtureError) -> [String: String] {
    guard let data = try? Data(contentsOf: root.appending(path: "index.json")) else {
      throw .indexUnreadable(reason: "unreadable")
    }
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let entries = object["fixtures"] as? [[String: Any]]
    else { throw .indexUnreadable(reason: "malformed") }
    var scenarios: [String: String] = [:]
    for entry in entries
    where entry["operation"] as? String == operation && entry["kind"] as? String == Self.payloadKind {
      guard let scenario = entry["scenario"] as? String, let path = entry["path"] as? String else {
        throw .indexUnreadable(reason: "malformedEntry")
      }
      scenarios[scenario] = path
    }
    return scenarios
  }

  /// The local-notification description for `scenario`.
  /// - Throws: `.unknownScenario` when the index has no such payload; `.fixtureUnreadable` when the file is missing,
  ///   is not a JSON object, or has no `aps.alert` object; `.indexUnreadable`.
  public func notification(for scenario: String) throws(DebugPushFixtureError) -> DebugNotificationSpec {
    guard let path = try payloadScenarios()[scenario] else { throw .unknownScenario(scenario) }
    guard let data = try? Data(contentsOf: root.appending(path: path)),
          var object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { throw .fixtureUnreadable(path: path) }

    switch scenario {
    case Self.undecodable:
      object["pulse"] = nil
    case Self.invalidFingerprint:
      guard var pulse = object["pulse"] as? [String: Any], var target = pulse["target"] as? [String: Any] else {
        throw .fixtureUnreadable(path: path)
      }
      target["fingerprint"] = "XYZ"
      pulse["target"] = target
      object["pulse"] = pulse
    default:
      break
    }

    guard let aps = object["aps"] as? [String: Any], let alert = aps["alert"] as? [String: Any],
          let userInfoJSON = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    else { throw .fixtureUnreadable(path: path) }

    let collapseId = (object["pulse"] as? [String: Any])?["collapseId"] as? String
    let level = (aps["interruption-level"] as? String).flatMap(PushInterruptionLevel.init(rawValue:))
    return DebugNotificationSpec(
      identifier: collapseId.flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString,
      title: alert["title"] as? String ?? "",
      body: alert["body"] as? String ?? "",
      categoryIdentifier: aps["category"] as? String ?? "",
      interruptionLevel: level ?? PushInterruptionLevel.contractFallback,
      playsSound: aps["sound"] as? String == "default",
      badge: Self.badge(aps["badge"]),
      userInfoJSON: userInfoJSON)
  }

  /// A JSON integer ≥ 0, or `nil` (a boolean, a fraction, a negative number or any other value).
  static func badge(_ value: Any?) -> Int? {
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
          !CFNumberIsFloatType(number), number.int64Value >= 0, number.int64Value <= Int64(Int32.max)
    else { return nil }
    return number.intValue
  }
}

/// Everything a `UNNotificationRequest` needs, as plain values. `DebugNotificationContent.make(from:)` maps it to
/// notification content.
public struct DebugNotificationSpec: Sendable, Equatable {
  /// `pulse.collapseId` when it is a non-empty string; otherwise a fresh UUID string, so replacement on Springboard
  /// follows the collapse id as an APNs collapse id does.
  public let identifier: String
  /// `aps.alert.title`, verbatim (the interpreter re-truncates).
  public let title: String
  /// `aps.alert.body`, verbatim.
  public let body: String
  /// `aps.category` verbatim, including an unknown value; `""` when absent.
  public let categoryIdentifier: String
  /// `aps["interruption-level"]` resolved with the contract fallback: unknown or absent → `.active`.
  public let interruptionLevel: PushInterruptionLevel
  /// `aps.sound == "default"`.
  public let playsSound: Bool
  /// `aps.badge` when it is an integer ≥ 0; `nil` (badge unchanged) otherwise.
  public let badge: Int?
  /// The whole fixture object, as the APNs payload would arrive in `userInfo`, JSON-serialised.
  public let userInfoJSON: Data

  public init(identifier: String, title: String, body: String, categoryIdentifier: String,
              interruptionLevel: PushInterruptionLevel, playsSound: Bool, badge: Int?, userInfoJSON: Data) {
    self.identifier = identifier
    self.title = title
    self.body = body
    self.categoryIdentifier = categoryIdentifier
    self.interruptionLevel = interruptionLevel
    self.playsSound = playsSound
    self.badge = badge
    self.userInfoJSON = userInfoJSON
  }
}

/// Why a push-payload fixture could not be turned into a notification.
public enum DebugPushFixtureError: Error, Sendable, Equatable, CustomStringConvertible {
  case environmentMissing
  case indexUnreadable(reason: String)
  case unknownScenario(String)
  case fixtureUnreadable(path: String)

  /// Short, value-free text for a log line's `reason=` field.
  public var description: String {
    switch self {
    case .environmentMissing: "environmentMissing"
    case .indexUnreadable: "indexUnreadable"
    case .unknownScenario: "unknownScenario"
    case .fixtureUnreadable: "fixtureUnreadable"
    }
  }
}
#endif
