import Foundation
import Testing
import ConnectionStore
import PulseKit
@testable import DebugSupport

@Suite struct DebugStateOverrideTests {
  /// Every `ConnectionState` case and variant, named by an exhaustive switch so a new case fails to compile here.
  private static func variant(of state: ConnectionState) -> String {
    switch state {
    case .loading(let starting): starting ? "loading.serverStarting" : "loading"
    case .live: "live"
    case .stale: "stale"
    case .unreachable: "unreachable"
    case .certificateNotTrusted: "certificateNotTrusted"
    case .serverUnhealthy(let reason):
      switch reason {
      case .bundle: "serverUnhealthy.bundle"
      case .api: "serverUnhealthy.api"
      case .decoding: "serverUnhealthy.decoding"
      case .nonPulse: "serverUnhealthy.nonPulse"
      }
    case .incompatible(let side):
      switch side {
      case .updateApp: "incompatible.updateApp"
      case .updateServer: "incompatible.updateServer"
      }
    }
  }

  private static let expectedVariants: Set<String> = [
    "loading", "loading.serverStarting", "live", "stale", "unreachable", "certificateNotTrusted",
    "serverUnhealthy.bundle", "serverUnhealthy.api", "serverUnhealthy.decoding", "serverUnhealthy.nonPulse",
    "incompatible.updateApp", "incompatible.updateServer",
  ]

  @Test("allCases covers every ConnectionState case and variant exactly once")
  func coversEveryVariant() {
    let now = Date(timeIntervalSince1970: 1_795_132_800)
    let variants = DebugStateOverride.allCases.map { Self.variant(of: $0.state(now: now)) }
    #expect(Set(variants) == Self.expectedVariants)
    #expect(variants.count == Self.expectedVariants.count)
  }

  @Test("Each override's raw value names the variant it produces", arguments: DebugStateOverride.allCases)
  func rawValueMatchesVariant(override: DebugStateOverride) {
    #expect(Self.variant(of: override.state(now: .now)) == override.rawValue)
  }

  @Test("Timestamps are relative to now")
  func timestamps() {
    let now = Date(timeIntervalSince1970: 1_795_132_800)
    #expect(DebugStateOverride.live.state(now: now) == .live(lastHeard: now))
    #expect(DebugStateOverride.stale.state(now: now) == .stale(lastHeard: now.addingTimeInterval(-125)))
  }

  @Test("Unhealthy overrides carry a realistic server reason")
  func unhealthyReasons() {
    #expect(DebugStateOverride.unhealthyBundle.state(now: .now)
      == .serverUnhealthy(reason: .bundle(kind: "missing", message: "Required estate model is missing.")))
    #expect(DebugStateOverride.unhealthyAPI.state(now: .now)
      == .serverUnhealthy(reason: .api(code: "INTERNAL_ERROR", message: "Unexpected server fault.")))
  }
}
