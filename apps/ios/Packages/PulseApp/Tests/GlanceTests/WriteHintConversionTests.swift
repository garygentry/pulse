import ConnectionStore
import Foundation
import GlanceCore
import PulseKit
import Testing
@testable import Glance

@Suite struct WriteHintConversionTests {
  static let at = Date(timeIntervalSince1970: 1_767_225_600)

  /// The stable on-disk strings, pinned literally. Never renamed, only added to.
  static let table: [(WriteDenial, String)] = [
    (.server(.known(.noTrustedIdentity)), "server:no-trusted-identity"),
    (.server(.known(.capabilityFalse)), "server:capability-false"),
    (.server(.unknown("future-denial")), "server:future-denial"),
    (.credentialNotReceived, "credential-not-received"),
    (.crossOrigin, "cross-origin"),
    (.proxyRefused, "proxy-refused"),
    (.unsupported, "unsupported"),
    (.notPushServer, "not-push-server"),
    (.refused(.untrustedIdentity), "refused:untrusted-identity"),
    (.refused(.deviceUnauthorized), "refused:device-unauthorized"),
  ]

  static var everyDenial: [WriteDenial] {
    DeviceWriteDenialCode.allCases.map { .server(.known($0)) }
      + [.server(.unknown("future-denial")), .credentialNotReceived, .crossOrigin, .proxyRefused, .unsupported,
         .notPushServer]
      + MutationRefusalReason.allCases.map { .refused($0) }
  }

  @Test("The stable-string table is pinned literally", arguments: 0..<table.count)
  func pinnedTable(_ index: Int) {
    let (denial, string) = Self.table[index]
    #expect(denial.stableString == string)
    #expect(WriteDenial(stableString: string) == denial)
  }

  @Test("Every WriteDenial round-trips through the record")
  func everyDenialRoundTrips() {
    for denial in Self.everyDenial {
      let hint = DeviceWriteHint(ack: false, silence: true, denial: denial, at: Self.at)
      let record = hint.record
      #expect(record == DeviceWriteHintRecord(ack: false, silence: true, denial: denial.stableString, at: Self.at))
      #expect(DeviceWriteHint(record) == hint)
    }
  }

  @Test("An unknown string reads as an unknown server denial")
  func unknownStrings() {
    for raw in ["bogus", "", "Unsupported", "server-unknown"] {
      #expect(DeviceWriteHint(DeviceWriteHintRecord(ack: false, silence: false, denial: raw, at: Self.at)).denial
              == .server(.unknown(raw)))
    }
    #expect(WriteDenial(stableString: "server:brand-new") == .server(.unknown("brand-new")))
    #expect(WriteDenial(stableString: "refused:brand-new") == .refused(.internal))
  }

  @Test("Both writes true → denial nil, even when the record carries one")
  func bothTrueDropsDenial() {
    let record = DeviceWriteHintRecord(ack: true, silence: true, denial: "server:capability-false", at: Self.at)
    #expect(DeviceWriteHint(record) == DeviceWriteHint(ack: true, silence: true, denial: nil, at: Self.at))
    #expect(DeviceWriteHint(ack: true, silence: true, denial: nil, at: Self.at).record.denial == nil)
  }

  @Test("A write false with no denial → server:capability-false", arguments: [(false, false), (true, false), (false, true)])
  func missingDenialNormalised(_ writes: (Bool, Bool)) {
    let record = DeviceWriteHintRecord(ack: writes.0, silence: writes.1, denial: nil, at: Self.at)
    #expect(DeviceWriteHint(record).denial == .server(.known(.capabilityFalse)))
  }
}
