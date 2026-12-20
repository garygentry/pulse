import Foundation
import Testing
import PulseKit
@testable import DebugSupport

@Suite struct DebugLaunchArgumentsTests {
  typealias Args = DebugLaunchArguments
  private static let exe = "/path/to/Pulse"

  private func parse(_ args: String...) -> DebugLaunchArguments { Args.parse([Self.exe] + args) }

  @Test("Debug builds expose every launch flag name")
  func flagNames() {
    #expect(DebugSupport.isAvailable)
    #expect(Args.allFlags == [
      "-PulseDebugMockServer", "-PulseDebugStateOverride", "-PulseStubScanner",
      "-PulseStubCameraPermission", "-PulseResetState", "-PulseDebugTimelinePausedOffset",
      "-PulseStubAPNsToken", "-PulseStubNotificationPermission", "-PulseDebugInjectNotification",
      "-PulseDebugBGRefreshNow", "-PulseDebugStickyArguments", "-PulseDebugSeedPushStatus",
      "-PulseDebugDelayNotificationsStart", "-PulseDebugWrites", "-PulseDebugInjectAction",
      "-PulseDebugWidgetGallery", "-PulseDebugLiveActivityUpdate",
    ])
    #expect(Args.allFlags.count == 17)
  }

  @Test("No arguments, or only argv[0], parse to empty defaults")
  func empty() {
    #expect(Args.parse([]) == Args())
    let parsed = Args.parse([Self.exe])
    #expect(parsed == Args())
    #expect(parsed.transportAllowance == nil)
    #expect(parsed.transportPolicy == .httpsOnly)
  }

  @Test("argv[0] is never read as a flag")
  func skipsExecutable() {
    #expect(Args.parse(["-PulseResetState"]).resetState == false)
  }

  // MARK: -PulseDebugMockServer

  @Test("Two mock servers keep argument order")
  func mockOrder() {
    let parsed = parse("-PulseDebugMockServer", "http://127.0.0.1:9001",
                       "-PulseDebugMockServer", "http://127.0.0.1:8001")
    #expect(parsed.mockServers.map(\.absoluteString) == ["http://127.0.0.1:9001", "http://127.0.0.1:8001"])
    #expect(parsed.ignored.isEmpty)
  }

  @Test("A duplicate mock server is dropped, the first kept")
  func mockDuplicate() {
    let parsed = parse("-PulseDebugMockServer", "http://127.0.0.1:9001",
                       "-PulseDebugMockServer", "http://127.0.0.1:8001",
                       "-PulseDebugMockServer", "http://127.0.0.1:9001/")
    #expect(parsed.mockServers.map(\.absoluteString) == ["http://127.0.0.1:9001", "http://127.0.0.1:8001"])
  }

  @Test("Accepted forms canonicalise", arguments: [
    ("http://127.0.0.1:8787", "http://127.0.0.1:8787"),
    ("http://127.0.0.1:8787/", "http://127.0.0.1:8787"),
    ("HTTP://127.0.0.1:1", "http://127.0.0.1:1"),
    ("http://127.0.0.1:65535", "http://127.0.0.1:65535"),
    ("http://127.10.0.1:4000", "http://127.10.0.1:4000"),
  ])
  func mockAccepted(raw: String, canonical: String) {
    #expect(parse("-PulseDebugMockServer", raw).mockServers.map(\.absoluteString) == [canonical])
  }

  @Test("Refused mock server forms", arguments: [
    ("https://127.0.0.1:1", Args.IgnoreReason.notHTTP),
    ("ftp://127.0.0.1:21", .notHTTP),
    ("http://localhost:8787", .notLoopback),
    ("http://[::1]:8787", .notLoopback),
    ("http://127.0.0.1", .missingPort),
    ("http://127.0.0.1:0", .missingPort),
    ("http://127.0.0.1:70000", .missingPort),
    ("http://127.0.0.1:8787/x", .extraComponents),
    ("http://127.0.0.1:8787?a=1", .extraComponents),
    ("http://127.0.0.1:8787#f", .extraComponents),
    ("http://u@127.0.0.1:8787", .extraComponents),
    ("http://u:p@127.0.0.1:8787", .extraComponents),
    ("http://pulse.example.com:8787", .notLoopback),
    ("http://127.01.0.1:1", .notLoopback),
    ("http://127.0.0.256:1", .notLoopback),
    ("http://127.0.0:1", .notLoopback),
    ("http://192.0.2.10:1", .notLoopback),
    ("http://0x7f.0.0.1:1", .notLoopback),
    ("not a url", .unparseable),
  ])
  func mockRefused(raw: String, reason: Args.IgnoreReason) {
    let parsed = parse("-PulseDebugMockServer", raw)
    #expect(parsed.mockServers.isEmpty)
    #expect(parsed.ignored == [.init(flag: Args.mockServerFlag, value: raw, reason: reason)])
    #expect(parsed.transportPolicy == .httpsOnly)
  }

  @Test("A mock flag with no value is missingValue, last or before another flag")
  func mockMissingValue() {
    let last = parse("-PulseDebugMockServer")
    #expect(last.ignored == [.init(flag: Args.mockServerFlag, value: nil, reason: .missingValue)])
    let beforeFlag = parse("-PulseDebugMockServer", "-PulseResetState")
    #expect(beforeFlag.ignored == [.init(flag: Args.mockServerFlag, value: nil, reason: .missingValue)])
    #expect(beforeFlag.resetState)
    #expect(beforeFlag.mockServers.isEmpty)
  }

  @Test("transportAllowance contains exactly the accepted endpoints")
  func allowance() throws {
    let parsed = parse("-PulseDebugMockServer", "http://127.0.0.1:9001",
                       "-PulseDebugMockServer", "http://localhost:9002",
                       "-PulseDebugMockServer", "http://127.0.0.1:9003")
    let allowance = try #require(parsed.transportAllowance)
    #expect(allowance.loopbackEndpoints == [
      .init(host: "127.0.0.1", port: 9001), .init(host: "127.0.0.1", port: 9003),
    ])
    #expect(parsed.transportPolicy == .debug(allowance))
    #expect(allowance.admits(URL(string: "http://127.0.0.1:9001")!))
    #expect(!allowance.admits(URL(string: "http://127.0.0.1:9002")!))
  }

  // MARK: -PulseDebugStateOverride

  @Test("Every override raw value parses", arguments: DebugStateOverride.allCases)
  func overrideParses(override: DebugStateOverride) {
    let parsed = parse("-PulseDebugStateOverride", override.rawValue)
    #expect(parsed.stateOverride == override)
    #expect(parsed.ignored.isEmpty)
  }

  @Test("An unknown override is unknownState; the last valid one wins")
  func overrideUnknownAndLastWins() {
    let unknown = parse("-PulseDebugStateOverride", "bogus")
    #expect(unknown.stateOverride == nil)
    #expect(unknown.ignored == [.init(flag: Args.stateOverrideFlag, value: "bogus", reason: .unknownState)])

    let twice = parse("-PulseDebugStateOverride", "live", "-PulseDebugStateOverride", "stale")
    #expect(twice.stateOverride == .stale)

    let laterBad = parse("-PulseDebugStateOverride", "live", "-PulseDebugStateOverride", "Live")
    #expect(laterBad.stateOverride == .live)
    #expect(laterBad.ignored.map(\.reason) == [.unknownState])
  }

  @Test("An override flag with no value is missingValue")
  func overrideMissing() {
    let parsed = parse("-PulseDebugStateOverride", "-PulseStubScanner", "x")
    #expect(parsed.stateOverride == nil)
    #expect(parsed.ignored == [.init(flag: Args.stateOverrideFlag, value: nil, reason: .missingValue)])
    #expect(parsed.stubScannerPayloads == ["x"])
  }

  // MARK: -PulseStubScanner

  @Test("Stub scanner payloads keep order and duplicates, verbatim")
  func stubPayloads() {
    let link = "pulse://connect?v=1&url=https%3A%2F%2Fpulse.example.com"
    let parsed = parse("-PulseStubScanner", link, "-PulseStubScanner", "garbage", "-PulseStubScanner", link)
    #expect(parsed.stubScannerPayloads == [link, "garbage", link])
  }

  @Test("A stub scanner flag with no value is missingValue")
  func stubMissing() {
    let parsed = parse("-PulseStubScanner")
    #expect(parsed.stubScannerPayloads.isEmpty)
    #expect(parsed.ignored == [.init(flag: Args.stubScannerFlag, value: nil, reason: .missingValue)])
  }

  // MARK: -PulseStubCameraPermission

  @Test("Camera permission: kept raw, last wins, absent is nil, missing value is ignored")
  func cameraPermission() {
    #expect(parse("-PulseStubCameraPermission", "denied").stubCameraPermission == "denied")
    #expect(parse("-PulseStubCameraPermission", "denied", "-PulseStubCameraPermission", "restricted")
      .stubCameraPermission == "restricted")
    #expect(parse("-PulseStubCameraPermission", "notARealValue").stubCameraPermission == "notARealValue")
    #expect(parse().stubCameraPermission == nil)
    let missing = parse("-PulseStubCameraPermission")
    #expect(missing.stubCameraPermission == nil)
    #expect(missing.ignored == [.init(flag: Args.stubCameraPermissionFlag, value: nil, reason: .missingValue)])
  }

  // MARK: -PulseResetState

  @Test("Reset is a bare flag; it does not consume the next argument")
  func reset() {
    #expect(parse("-PulseResetState").resetState)
    #expect(!parse().resetState)
    let parsed = parse("-PulseResetState", "-PulseDebugStateOverride", "live")
    #expect(parsed.resetState)
    #expect(parsed.stateOverride == .live)
  }

  // MARK: -PulseDebugTimelinePausedOffset

  @Test("A positive whole number of seconds parses")
  func pausedOffsetParses() {
    let parsed = parse("-PulseDebugTimelinePausedOffset", "90000")
    #expect(parsed.timelinePausedOffset == .seconds(90000))
    #expect(parsed.ignored.isEmpty)
    #expect(parse().timelinePausedOffset == nil)
  }

  @Test("Refused paused offsets are notPositiveSeconds", arguments: ["0", "-5", "1.5", "abc", "1234567890"])
  func pausedOffsetRefused(raw: String) {
    let parsed = parse("-PulseDebugTimelinePausedOffset", raw)
    #expect(parsed.timelinePausedOffset == nil)
    #expect(parsed.ignored == [.init(flag: Args.timelinePausedOffsetFlag, value: raw, reason: .notPositiveSeconds)])
  }

  @Test("A paused offset flag with no value is missingValue, last or before another flag")
  func pausedOffsetMissing() {
    let last = parse("-PulseDebugTimelinePausedOffset")
    #expect(last.timelinePausedOffset == nil)
    #expect(last.ignored == [.init(flag: Args.timelinePausedOffsetFlag, value: nil, reason: .missingValue)])
    let beforeFlag = parse("-PulseDebugTimelinePausedOffset", "-PulseResetState")
    #expect(beforeFlag.resetState)
    #expect(beforeFlag.ignored == [.init(flag: Args.timelinePausedOffsetFlag, value: nil, reason: .missingValue)])
  }

  // MARK: -PulseDebugDelayNotificationsStart

  @Test("Delay: 1...60000 ms parse, everything else is invalidDelay, missing is missingValue, last wins")
  func delayStart() {
    #expect(parse("-PulseDebugDelayNotificationsStart", "2000").delayNotificationsStartMs == 2000)
    #expect(parse("-PulseDebugDelayNotificationsStart", "60000").delayNotificationsStartMs == 60000)
    #expect(parse("-PulseDebugDelayNotificationsStart", "1").delayNotificationsStartMs == 1)
    #expect(parse("-PulseDebugDelayNotificationsStart", "30000").ignored.isEmpty)
    for raw in ["0", "-5", "60001", "1.5", "abc", "", "+5", "0x10"] {
      let parsed = parse("-PulseDebugDelayNotificationsStart", raw)
      #expect(parsed.delayNotificationsStartMs == nil, "\(raw)")
      #expect(parsed.ignored == [.init(flag: Args.delayNotificationsStartFlag, value: raw, reason: .invalidDelay)])
    }
    let missing = parse("-PulseDebugDelayNotificationsStart")
    #expect(missing.delayNotificationsStartMs == nil)
    #expect(missing.ignored == [.init(flag: Args.delayNotificationsStartFlag, value: nil, reason: .missingValue)])
    let beforeFlag = parse("-PulseDebugDelayNotificationsStart", "-PulseResetState")
    #expect(beforeFlag.resetState)
    #expect(beforeFlag.ignored.map(\.reason) == [.missingValue])
    #expect(parse("-PulseDebugDelayNotificationsStart", "2000", "-PulseDebugDelayNotificationsStart", "500")
      .delayNotificationsStartMs == 500)
    #expect(parse().delayNotificationsStartMs == nil)
  }

  // MARK: -PulseDebugSeedPushStatus

  @Test("Seed key: letters 1…32 parse; other syntax is unknownStatusKey; missing is missingStatusKey")
  func seedKey() {
    let parsed = parse("-PulseDebugSeedPushStatus", "refreshOverdue")
    #expect(parsed.seedPushStatus == "refreshOverdue")
    #expect(parsed.ignored.isEmpty)
    // Membership is not checked here: any letters-only key is accepted.
    #expect(parse("-PulseDebugSeedPushStatus", "notARealKey").seedPushStatus == "notARealKey")
    #expect(parse("-PulseDebugSeedPushStatus", String(repeating: "a", count: 32)).seedPushStatus != nil)
    for raw in ["refresh-overdue", "", String(repeating: "a", count: 33), "on1", "é"] {
      let refused = parse("-PulseDebugSeedPushStatus", raw)
      #expect(refused.seedPushStatus == nil, "\(raw)")
      #expect(refused.ignored == [.init(flag: Args.seedPushStatusFlag, value: raw, reason: .unknownStatusKey)])
    }
    let missing = parse("-PulseDebugSeedPushStatus")
    #expect(missing.seedPushStatus == nil)
    #expect(missing.ignored == [.init(flag: Args.seedPushStatusFlag, value: nil, reason: .missingStatusKey)])
    #expect(parse("-PulseDebugSeedPushStatus", "on", "-PulseDebugSeedPushStatus", "off").seedPushStatus == "off")
  }

  // MARK: -PulseStubAPNsToken

  @Test("APNs token: lowercase hex 64…200 accepted; others notAPNsToken, never lower-cased; last wins")
  func apnsToken() {
    let zeros = String(repeating: "0", count: 64)
    #expect(parse("-PulseStubAPNsToken", zeros).stubAPNsTokenHex == zeros)
    let long = String(repeating: "a", count: 200)
    #expect(parse("-PulseStubAPNsToken", long).stubAPNsTokenHex == long)
    let upper = String(repeating: "A", count: 64)
    for raw in [String(repeating: "0", count: 63), String(repeating: "0", count: 201), upper,
                String(repeating: "g", count: 64)] {
      let refused = parse("-PulseStubAPNsToken", raw)
      #expect(refused.stubAPNsTokenHex == nil)
      #expect(refused.ignored == [.init(flag: Args.stubAPNsTokenFlag, value: raw, reason: .notAPNsToken)])
    }
    let missing = parse("-PulseStubAPNsToken")
    #expect(missing.stubAPNsTokenHex == nil)
    #expect(missing.ignored == [.init(flag: Args.stubAPNsTokenFlag, value: nil, reason: .missingValue)])
    let ones = String(repeating: "1", count: 64)
    #expect(parse("-PulseStubAPNsToken", zeros, "-PulseStubAPNsToken", ones).stubAPNsTokenHex == ones)
  }

  // MARK: -PulseStubNotificationPermission

  @Test("Every notification permission raw value parses", arguments: DebugNotificationPermission.allCases)
  func permission(value: DebugNotificationPermission) {
    let parsed = parse("-PulseStubNotificationPermission", value.rawValue)
    #expect(parsed.stubNotificationPermission == value)
    #expect(parsed.ignored.isEmpty)
  }

  @Test("Unknown notification permissions are unknownPermission; missing is missingValue")
  func permissionRefused() {
    #expect(DebugNotificationPermission.allCases.map(\.rawValue)
      == ["notDetermined", "granted", "denied", "alertsOff", "timeSensitiveOff"])
    for raw in ["Granted", "allowed"] {
      let parsed = parse("-PulseStubNotificationPermission", raw)
      #expect(parsed.stubNotificationPermission == nil)
      #expect(parsed.ignored == [.init(flag: Args.stubNotificationPermissionFlag, value: raw,
                                       reason: .unknownPermission)])
    }
    let missing = parse("-PulseStubNotificationPermission")
    #expect(missing.ignored == [.init(flag: Args.stubNotificationPermissionFlag, value: nil, reason: .missingValue)])
    #expect(parse("-PulseStubNotificationPermission", "denied", "-PulseStubNotificationPermission", "granted")
      .stubNotificationPermission == .granted)
  }

  // MARK: -PulseDebugInjectNotification

  @Test("Inject scenarios keep order and duplicates; bad syntax is invalidScenarioName")
  func inject() {
    let parsed = parse("-PulseDebugInjectNotification", "firing-critical",
                       "-PulseDebugInjectNotification", "resolved",
                       "-PulseDebugInjectNotification", "firing-critical")
    #expect(parsed.injectNotificationScenarios == ["firing-critical", "resolved", "firing-critical"])
    #expect(parsed.ignored.isEmpty)
    for raw in ["Firing_Critical", "", String(repeating: "a", count: 65)] {
      let refused = parse("-PulseDebugInjectNotification", raw)
      #expect(refused.injectNotificationScenarios.isEmpty)
      #expect(refused.ignored == [.init(flag: Args.injectNotificationFlag, value: raw, reason: .invalidScenarioName)])
    }
    let missing = parse("-PulseDebugInjectNotification")
    #expect(missing.ignored == [.init(flag: Args.injectNotificationFlag, value: nil, reason: .missingValue)])
  }

  // MARK: Bare push flags

  @Test("BG refresh and sticky are bare flags that set their booleans")
  func boolFlags() {
    #expect(parse("-PulseDebugBGRefreshNow").backgroundRefreshNow)
    #expect(parse("-PulseDebugStickyArguments").stickyArguments)
    #expect(!parse().backgroundRefreshNow)
    #expect(!parse().stickyArguments)
    let parsed = parse("-PulseDebugBGRefreshNow", "-PulseDebugStickyArguments", "-PulseResetState")
    #expect(parsed.backgroundRefreshNow && parsed.stickyArguments && parsed.resetState)
    #expect(parsed.ignored.isEmpty)
  }

  @Test("The memberwise defaults equal parsing argv[0] alone")
  func memberwiseDefaults() {
    let defaults = Args()
    #expect(defaults == Args.parse([Self.exe]))
    #expect(defaults.stubAPNsTokenHex == nil)
    #expect(defaults.stubNotificationPermission == nil)
    #expect(defaults.injectNotificationScenarios.isEmpty)
    #expect(!defaults.backgroundRefreshNow)
    #expect(!defaults.stickyArguments)
    #expect(defaults.seedPushStatus == nil)
    #expect(defaults.delayNotificationsStartMs == nil)
    #expect(defaults.writesMode.isEmpty)
    #expect(defaults.injectAction == nil)
    #expect(!defaults.widgetGallery)
    #expect(defaults.liveActivityUpdateScenario == nil)
  }

  // MARK: -PulseDebugWrites

  static let acceptedWrites: [(String, DebugWritesMode)] =
    [("available", DebugWritesMode(availability: .available)),
     ("denied:credential-not-received", DebugWritesMode(availability: .deviceBlockOmitted)),
     ("latency:0", DebugWritesMode(latency: .milliseconds(0))),
     ("latency:60000", DebugWritesMode(latency: .milliseconds(60_000)))]
    + DeviceWriteDenialCode.allCases.map { ("denied:\($0.rawValue)", DebugWritesMode(availability: .denied($0))) }

  @Test("Accepted writes modes", arguments: acceptedWrites)
  func writesAccepted(raw: String, expected: DebugWritesMode) {
    let parsed = parse("-PulseDebugWrites", raw)
    #expect(parsed.writesMode == expected)
    #expect(!parsed.writesMode.isEmpty)
    #expect(parsed.ignored.isEmpty)
  }

  @Test("Every denial code is accepted (iterated)", arguments: DeviceWriteDenialCode.allCases)
  func writesEveryDenial(code: DeviceWriteDenialCode) {
    #expect(parse("-PulseDebugWrites", "denied:\(code.rawValue)").writesMode.availability == .denied(code))
  }

  @Test("Refused writes modes", arguments: [
    ("latency:60001", Args.IgnoreReason.invalidLatency),
    ("latency:-1", .invalidLatency),
    ("latency:abc", .invalidLatency),
    ("latency:", .invalidLatency),
    ("latency:000001", .invalidLatency),
    ("denied:nope", .unknownDenialReason),
    ("denied:", .unknownDenialReason),
    ("bogus", .invalidWritesMode),
    ("Available", .invalidWritesMode),
  ])
  func writesRefused(raw: String, reason: Args.IgnoreReason) {
    let parsed = parse("-PulseDebugWrites", raw)
    #expect(parsed.writesMode.isEmpty)
    #expect(parsed.ignored == [Args.IgnoredArgument(flag: "-PulseDebugWrites", value: raw, reason: reason)])
  }

  @Test("A writes flag with no value is missingValue, last or before another flag")
  func writesMissing() {
    let last = parse("-PulseDebugWrites")
    #expect(last.writesMode.isEmpty)
    #expect(last.ignored == [Args.IgnoredArgument(flag: "-PulseDebugWrites", value: nil, reason: .missingValue)])
    let before = parse("-PulseDebugWrites", "-PulseResetState")
    #expect(before.resetState)
    #expect(before.ignored == [Args.IgnoredArgument(flag: "-PulseDebugWrites", value: nil, reason: .missingValue)])
  }

  @Test("Availability and latency merge across occurrences; each is last-valid-wins")
  func writesMerge() {
    #expect(parse("-PulseDebugWrites", "denied:no-trusted-identity", "-PulseDebugWrites", "latency:4000").writesMode
            == DebugWritesMode(availability: .denied(.noTrustedIdentity), latency: .milliseconds(4000)))
    let last = parse("-PulseDebugWrites", "latency:10", "-PulseDebugWrites", "available",
                     "-PulseDebugWrites", "latency:20", "-PulseDebugWrites", "denied:push-inactive",
                     "-PulseDebugWrites", "bogus", "-PulseDebugWrites", "latency:99999")
    #expect(last.writesMode == DebugWritesMode(availability: .denied(.pushInactive), latency: .milliseconds(20)))
    #expect(last.ignored.map(\.reason) == [.invalidWritesMode, .invalidLatency])
  }

  @Test("The spec example parses as documented")
  func glanceExample() {
    let args = parse("-PulseDebugMockServer", "http://127.0.0.1:8787",
                     "-PulseDebugWrites", "denied:no-trusted-identity",
                     "-PulseDebugWrites", "latency:4000",
                     "-PulseDebugInjectAction", "firing-critical", "PULSE_SILENCE_1H", "Planned maintenance on host")
    #expect(args.writesMode == DebugWritesMode(availability: .denied(.noTrustedIdentity), latency: .milliseconds(4000)))
    #expect(args.injectAction?.text == "Planned maintenance on host")
    #expect(args.ignored.isEmpty)
  }

  // MARK: -PulseDebugInjectAction

  @Test("Inject action without text, every known action")
  func injectActionNoText() {
    for identifier in DebugActionInjection.knownActions {
      let parsed = parse("-PulseDebugInjectAction", "firing-critical", identifier, "-PulseResetState")
      #expect(parsed.injectAction == DebugActionInjection(fixture: "firing-critical", actionIdentifier: identifier,
                                                          text: nil))
      #expect(parsed.resetState)
      #expect(parsed.ignored.isEmpty)
    }
    #expect(parse("-PulseDebugInjectAction", "firing-critical", "PULSE_ACK").injectAction?.text == nil)
  }

  @Test("Inject action with text, including newlines and exactly maxTextBytes")
  func injectActionText() {
    let parsed = parse("-PulseDebugInjectAction", "firing-critical", "PULSE_SILENCE_4H", "line one\nline two")
    #expect(parsed.injectAction == DebugActionInjection(fixture: "firing-critical",
                                                        actionIdentifier: "PULSE_SILENCE_4H",
                                                        text: "line one\nline two"))
    let max = String(repeating: "a", count: DebugActionInjection.maxTextBytes)
    #expect(parse("-PulseDebugInjectAction", "f", "PULSE_ACK", max).injectAction?.text == max)
  }

  @Test("A text starting with - is read as no text and stays a separate argument")
  func injectActionDashText() {
    let parsed = parse("-PulseDebugInjectAction", "firing-critical", "PULSE_ACK", "-PulseDebugWidgetGallery")
    #expect(parsed.injectAction?.text == nil)
    #expect(parsed.injectAction?.actionIdentifier == "PULSE_ACK")
    #expect(parsed.widgetGallery)
    let unknown = parse("-PulseDebugInjectAction", "firing-critical", "PULSE_ACK", "-not a flag")
    #expect(unknown.injectAction?.text == nil)
    #expect(unknown.ignored.isEmpty)
  }

  @Test("An unknown or missing action identifier is unknownActionIdentifier")
  func injectActionUnknown() {
    let unknown = parse("-PulseDebugInjectAction", "firing-critical", "PULSE_NOPE")
    #expect(unknown.injectAction == nil)
    #expect(unknown.ignored == [Args.IgnoredArgument(flag: "-PulseDebugInjectAction", value: "PULSE_NOPE",
                                                     reason: .unknownActionIdentifier)])
    let missing = parse("-PulseDebugInjectAction", "firing-critical")
    #expect(missing.injectAction == nil)
    #expect(missing.ignored == [Args.IgnoredArgument(flag: "-PulseDebugInjectAction", value: nil,
                                                     reason: .unknownActionIdentifier)])
    let none = parse("-PulseDebugInjectAction")
    #expect(none.ignored == [Args.IgnoredArgument(flag: "-PulseDebugInjectAction", value: nil,
                                                  reason: .missingValue)])
  }

  @Test("An invalid fixture is invalidScenarioName and consumes its action token")
  func injectActionBadFixture() {
    let parsed = parse("-PulseDebugInjectAction", "Firing_Critical", "PULSE_ACK", "-PulseResetState")
    #expect(parsed.injectAction == nil)
    #expect(parsed.resetState)
    #expect(parsed.ignored == [Args.IgnoredArgument(flag: "-PulseDebugInjectAction", value: "Firing_Critical",
                                                    reason: .invalidScenarioName)])
    // The action token is not consumed when it is a flag.
    let flagNext = parse("-PulseDebugInjectAction", "BAD", "-PulseDebugWidgetGallery")
    #expect(flagNext.widgetGallery)
  }

  @Test("A control character or an over-long text refuses the whole injection")
  func injectActionBadText() {
    for text in ["tab\there", "bell\u{07}", "cr\r", "nul\u{0}", String(repeating: "a", count: 2049),
                 String(repeating: "é", count: 1025)] {
      let parsed = parse("-PulseDebugInjectAction", "firing-critical", "PULSE_SILENCE_1H", text)
      #expect(parsed.injectAction == nil)
      #expect(parsed.ignored == [Args.IgnoredArgument(flag: "-PulseDebugInjectAction", value: text,
                                                      reason: .invalidActionText)])
    }
  }

  @Test("The last valid inject action wins")
  func injectActionLastWins() {
    let parsed = parse("-PulseDebugInjectAction", "firing-critical", "PULSE_ACK",
                       "-PulseDebugInjectAction", "resolved", "PULSE_SILENCE_24H", "Reason text here",
                       "-PulseDebugInjectAction", "firing-warning", "PULSE_NOPE")
    #expect(parsed.injectAction == DebugActionInjection(fixture: "resolved", actionIdentifier: "PULSE_SILENCE_24H",
                                                        text: "Reason text here"))
    #expect(parsed.ignored.map(\.reason) == [.unknownActionIdentifier])
  }

  // MARK: -PulseDebugWidgetGallery, -PulseDebugLiveActivityUpdate

  @Test("The gallery flag is valueless; it does not consume the next argument")
  func galleryFlag() {
    #expect(parse("-PulseDebugWidgetGallery").widgetGallery)
    let parsed = parse("-PulseDebugWidgetGallery", "positional", "-PulseResetState")
    #expect(parsed.widgetGallery && parsed.resetState)
    #expect(parsed.ignored.isEmpty)
  }

  @Test("Live Activity scenario: grammar, missing value, last valid wins")
  func liveActivityScenario() {
    #expect(parse("-PulseDebugLiveActivityUpdate", "update-firing").liveActivityUpdateScenario == "update-firing")
    let bad = parse("-PulseDebugLiveActivityUpdate", "Update_Firing")
    #expect(bad.liveActivityUpdateScenario == nil)
    #expect(bad.ignored == [Args.IgnoredArgument(flag: "-PulseDebugLiveActivityUpdate", value: "Update_Firing",
                                                 reason: .invalidScenarioName)])
    let long = String(repeating: "a", count: 65)
    #expect(parse("-PulseDebugLiveActivityUpdate", long).ignored.map(\.reason) == [.invalidScenarioName])
    #expect(parse("-PulseDebugLiveActivityUpdate").ignored
            == [Args.IgnoredArgument(flag: "-PulseDebugLiveActivityUpdate", value: nil, reason: .missingValue)])
    let last = parse("-PulseDebugLiveActivityUpdate", "end-resolved", "-PulseDebugLiveActivityUpdate", "update-silenced",
                     "-PulseDebugLiveActivityUpdate", "BAD")
    #expect(last.liveActivityUpdateScenario == "update-silenced")
  }

  // MARK: Sticky arguments

  @Test("Sticky: save drops the one-shot flags; resolve serves one argument-less launch, then deletes the file")
  func stickyResolve() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "sticky-\(UUID().uuidString)")
    let file = directory.appending(path: "PulseDebugStickyArguments.plist")
    let original = DebugStickyArguments.fileURL
    DebugStickyArguments.fileURL = file
    defer {
      DebugStickyArguments.fileURL = original
      try? FileManager.default.removeItem(at: directory)
    }
    #expect(DebugStickyArguments.fileURL == file)
    #expect(original.lastPathComponent == "PulseDebugStickyArguments.plist")
    #expect(original.deletingLastPathComponent().lastPathComponent == "Caches")

    let raw = ["-PulseResetState", "-PulseDebugMockServer", "http://127.0.0.1:9001",
               "-PulseDebugInjectNotification", "firing-critical", "-PulseDebugBGRefreshNow",
               "-PulseDebugStickyArguments", "-PulseStubAPNsToken", String(repeating: "0", count: 64),
               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"]
    let carried = ["-PulseDebugMockServer", "http://127.0.0.1:9001",
                   "-PulseStubAPNsToken", String(repeating: "0", count: 64),
                   "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"]

    // Not sticky: nothing is written.
    DebugStickyArguments.save(raw, for: Args.parse([Self.exe] + raw.filter { $0 != "-PulseDebugStickyArguments" }))
    #expect(!FileManager.default.fileExists(atPath: file.path))

    DebugStickyArguments.save(raw, for: Args.parse([Self.exe] + raw))
    #expect(FileManager.default.fileExists(atPath: file.path))

    // A launch with any debug flag ignores the file and keeps it.
    let flagged = [Self.exe, "-PulseResetState"]
    #expect(DebugStickyArguments.resolve(flagged) == flagged)
    #expect(FileManager.default.fileExists(atPath: file.path))

    // The first argument-less launch gets the saved list once.
    let resolved = DebugStickyArguments.resolve([Self.exe])
    #expect(resolved == [Self.exe] + carried)
    #expect(!FileManager.default.fileExists(atPath: file.path))
    let parsed = Args.parse(resolved)
    #expect(!parsed.resetState && !parsed.backgroundRefreshNow && !parsed.stickyArguments)
    #expect(parsed.injectNotificationScenarios.isEmpty)
    #expect(parsed.mockServers.map(\.absoluteString) == ["http://127.0.0.1:9001"])

    // The next argument-less launch gets its own arguments.
    #expect(DebugStickyArguments.resolve([Self.exe, "-AppleLanguages", "(en)"]) == [Self.exe, "-AppleLanguages", "(en)"])
  }

  @Test("Sticky: inject-action and Live Activity flags drop with all their values; writes and gallery are carried")
  func stickyGlanceFlags() {
    let raw = ["-PulseDebugInjectAction", "f", "PULSE_ACK", "text",
               "-PulseDebugWrites", "denied:capability-false",
               "-PulseDebugLiveActivityUpdate", "s",
               "-PulseDebugWidgetGallery",
               "-PulseDebugInjectAction", "f", "PULSE_ACK", "-PulseDebugWrites", "latency:10",
               "-PulseDebugLiveActivityUpdate", "-PulseDebugInjectNotification", "x", "positional"]
    #expect(DebugStickyArguments.carriedArguments(raw) == [
      "-PulseDebugWrites", "denied:capability-false", "-PulseDebugWidgetGallery",
      "-PulseDebugWrites", "latency:10", "positional",
    ])
    #expect(DebugStickyArguments.notCarriedValueCount == [
      "-PulseDebugInjectNotification": 1, "-PulseDebugInjectAction": 3, "-PulseDebugLiveActivityUpdate": 1,
    ])
  }

  // MARK: Mixed

  @Test("Unrelated arguments are ignored silently, including Foundation-style pairs")
  func unrelated() {
    let parsed = parse("-AppleLanguages", "(en)", "-PulseResetState", "positional",
                       "-PulseDebugMockServer", "http://127.0.0.1:9001", "-NSDoubleLocalizedStrings", "YES")
    #expect(parsed.resetState)
    #expect(parsed.mockServers.map(\.absoluteString) == ["http://127.0.0.1:9001"])
    #expect(parsed.ignored.isEmpty)
  }

  @Test("isLoopbackIPv4Literal edge cases")
  func loopbackLiteral() {
    #expect(Args.isLoopbackIPv4Literal("127.0.0.1"))
    #expect(Args.isLoopbackIPv4Literal("127.255.255.255"))
    #expect(Args.isLoopbackIPv4Literal("127.0.0.0"))
    #expect(!Args.isLoopbackIPv4Literal("127.00.0.1"))
    #expect(!Args.isLoopbackIPv4Literal("127.0.0.1."))
    #expect(!Args.isLoopbackIPv4Literal("127..0.1"))
    #expect(!Args.isLoopbackIPv4Literal("127.0.0.+1"))
    #expect(!Args.isLoopbackIPv4Literal("127.0.0.١"))
    #expect(!Args.isLoopbackIPv4Literal("192.0.2.10"))
    #expect(!Args.isLoopbackIPv4Literal(""))
  }

  @Test("logIgnored does not crash with entries")
  func logIgnoredRuns() {
    parse("-PulseDebugMockServer", "https://pulse.example.com:1", "-PulseStubScanner").logIgnored()
  }
}
