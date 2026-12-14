import Foundation
import PulseKit
import Testing
@testable import GlanceCore

@Suite struct WriteAvailabilityTests {
  static let key = GlanceServerKey(UUID(uuidString: "6F1C2B4A-0D3E-4F5A-8B9C-112233445566")!)
  static let at = Date(timeIntervalSince1970: 1_700_000_000)
  static let writes: [ServerCapability] = [KnownCapability.push, KnownCapability.writes]

  static func hint(_ ack: Bool, _ silence: Bool, _ denial: WriteDenial? = nil) -> DeviceWriteHint {
    DeviceWriteHint(ack: ack, silence: silence, denial: denial, at: at)
  }

  static func decide(
    push: Bool = true, capabilities: [ServerCapability]? = writes, hint: DeviceWriteHint?
  ) -> WriteAvailability {
    WriteAvailability.decide(server: key, isPushServer: push, capabilities: capabilities, hint: hint)
  }

  @Test func noneIsNothingUnsupported() {
    #expect(WriteAvailability.none == WriteAvailability(ack: false, silence: false, reason: .unsupported))
  }

  @Test func row1NotPushServerWinsOverEverything() {
    let expected = WriteAvailability(ack: false, silence: false, reason: .notPushServer)
    #expect(Self.decide(push: false, hint: Self.hint(true, true)) == expected)
    #expect(Self.decide(push: false, capabilities: nil, hint: nil) == expected)
  }

  @Test func row2NilCapabilitiesIsUnsupported() {
    #expect(Self.decide(capabilities: nil, hint: Self.hint(true, true)) == .none)
  }

  @Test func row2PreWritesServerIsUnsupportedNeverCredentialNotReceived() {
    let result = Self.decide(
      capabilities: [KnownCapability.push], hint: Self.hint(false, false, .credentialNotReceived))
    #expect(result == .none)
    #expect(result.reason != .credentialNotReceived)
  }

  @Test func row3NilHintIsUnsupported() {
    #expect(Self.decide(hint: nil) == .none)
  }

  @Test func row4BothTrueHasNoReason() {
    #expect(Self.decide(hint: Self.hint(true, true, .unsupported)) == WriteAvailability(ack: true, silence: true, reason: nil))
  }

  @Test func row4PartialHintPassesDenialThrough() {
    let denial = WriteDenial.server(.known(.noTrustedIdentity))
    #expect(Self.decide(hint: Self.hint(true, false, denial)) == WriteAvailability(ack: true, silence: false, reason: denial))
    #expect(Self.decide(hint: Self.hint(false, true, denial)) == WriteAvailability(ack: false, silence: true, reason: denial))
    #expect(Self.decide(hint: Self.hint(false, false, .crossOrigin)) == WriteAvailability(ack: false, silence: false, reason: .crossOrigin))
  }

  @Test func row4MissingDenialBecomesUnsupported() {
    #expect(Self.decide(hint: Self.hint(true, false)) == WriteAvailability(ack: true, silence: false, reason: .unsupported))
  }
}
