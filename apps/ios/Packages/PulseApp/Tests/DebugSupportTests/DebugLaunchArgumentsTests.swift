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
    ])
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
