import ConnectionStore
import Foundation
import NotificationsCore
import PulseKit
import Testing
@testable import Notifications

@Suite("Settings › Notifications section rules")
struct NotificationsSettingsSectionTests {
  @Test("isVisible is the OR of its four inputs, over all 16 combinations")
  func isVisibleTruthTable() {
    var count = 0
    for mask in 0..<16 {
      let pairing = mask & 1 != 0
      let removed = mask & 2 != 0
      let warnings = mask & 4 != 0
      let advertised = mask & 8 != 0
      let visible = NotificationsSettingsSection.isVisible(
        hasPairing: pairing, removedNoticePending: removed, hasWarnings: warnings,
        anyServerAdvertisesPush: advertised)
      #expect(visible == (mask != 0), "mask \(mask)")
      count += 1
    }
    #expect(count == 16)
  }

  private static func server(_ nickname: String, capabilities: [ServerCapability]?) -> SavedServer {
    SavedServer(
      id: ServerID(raw: UUID()), baseURL: URL(string: "https://\(nickname).example.com")!, nickname: nickname,
      lastHandshake: capabilities.map {
        HandshakeRecord(outcome: .known(.compatible), contract: nil, capabilities: $0,
                        at: Date(timeIntervalSince1970: 1_800_000_000))
      })
  }

  @Test("anyServerAdvertisesPush reads lastHandshake capabilities only")
  func anyServerAdvertisesPushReadsLastHandshake() {
    let section = NotificationsSettingsSection.self
    #expect(section.anyServerAdvertisesPush([]) == false)
    #expect(section.anyServerAdvertisesPush([Self.server("a", capabilities: nil)]) == false)
    #expect(section.anyServerAdvertisesPush([Self.server("a", capabilities: [])]) == false)
    #expect(section.anyServerAdvertisesPush([Self.server("a", capabilities: ["pushy", "Push", "future"])]) == false)
    #expect(section.anyServerAdvertisesPush([Self.server("a", capabilities: ["future", KnownCapability.push])]))
    #expect(section.anyServerAdvertisesPush([
      Self.server("a", capabilities: nil), Self.server("b", capabilities: ["push"]),
    ]))
  }

  @Test("Every status has at least one detail line, with and without a server name and error",
        arguments: NotificationStatusFixtures.allStatuses)
  func detailLinesNonEmptyForEveryStatus(_ status: NotificationStatus) {
    for name in ["Home lab", nil] as [String?] {
      for error in [nil] + [RegistrationErrorCode.apnsUnavailable, .storage, .timeout] {
        #expect(!NotificationStatusDetail.lines(for: status, serverName: name, lastError: error).isEmpty)
      }
    }
  }

  @Test("registrationFailed prepends the APNs or storage cause line")
  func registrationFailedRefinements() {
    let plain = NotificationStatusDetail.lines(for: .registrationFailed, serverName: nil, lastError: nil)
    #expect(plain.map(\.key) == [NotificationsStrings.detailRegistrationFailed.key])
    let other = NotificationStatusDetail.lines(for: .registrationFailed, serverName: nil, lastError: .timeout)
    #expect(other.map(\.key) == [NotificationsStrings.detailRegistrationFailed.key])
    let apns = NotificationStatusDetail.lines(for: .registrationFailed, serverName: nil, lastError: .apnsUnavailable)
    #expect(apns.map(\.key) == [NotificationsStrings.detailRegistrationFailedAPNs.key,
                                NotificationsStrings.detailRegistrationFailed.key])
    let storage = NotificationStatusDetail.lines(for: .registrationFailed, serverName: nil, lastError: .storage)
    #expect(storage.map(\.key) == [NotificationsStrings.detailRegistrationFailedStorage.key,
                                   NotificationsStrings.detailRegistrationFailed.key])
  }

  @Test("lastError refines only registrationFailed")
  func lastErrorIgnoredElsewhere() {
    for status in NotificationStatusFixtures.allStatuses where status != .registrationFailed {
      let a = NotificationStatusDetail.lines(for: status, serverName: "Home lab", lastError: nil).map(\.key)
      let b = NotificationStatusDetail.lines(for: status, serverName: "Home lab", lastError: .storage).map(\.key)
      #expect(a == b)
    }
  }
}
