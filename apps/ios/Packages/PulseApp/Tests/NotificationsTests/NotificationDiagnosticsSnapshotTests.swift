import Foundation
import NotificationsCore
import PulseKit
import Testing
@testable import Notifications

@Suite("NotificationDiagnosticsSnapshot")
struct NotificationDiagnosticsSnapshotTests {
  static let granted = PermissionSnapshot(authorization: .authorized, lockScreen: .enabled,
                                          notificationCenter: .enabled, alertStyle: .enabled,
                                          timeSensitive: .disabled)

  static func make(record: PairingRecord?, build: PushEnvironment = .production,
                   permission: PermissionSnapshot? = granted) -> NotificationDiagnosticsSnapshot {
    NotificationDiagnosticsSnapshot.make(pushServerName: record == nil ? nil : "pulse-a", record: record,
                                         status: record == nil ? .off : .on, buildEnvironment: build,
                                         permission: permission, defaults: .empty)
  }

  @Test("No stored property is named after a credential, token or APNs value")
  func noSecretNamedProperty() {
    let snapshot = Self.make(record: PairingFixtures.record(confirmed: true))
    let labels = Mirror(reflecting: snapshot).children.compactMap(\.label)
    #expect(labels.count == 9)
    for label in labels {
      let lower = label.lowercased()
      #expect(!lower.contains("credential"), "\(label)")
      #expect(!lower.contains("token"), "\(label)")
      #expect(!lower.contains("apns"), "\(label)")
    }
  }

  @Test("make takes the device id from the record")
  func makeUsesFixtureDeviceID() {
    var record = PairingFixtures.record(confirmed: true)
    record.lastError = RegistrationErrorSummary(code: .timeout, at: PairingFixtures.registeredAt)
    let s = Self.make(record: record)
    #expect(s.deviceID == "dev_AAAAAAAAAAA")
    #expect(s.pushServerName == "pulse-a")
    #expect(s.lastRefreshAt == PairingFixtures.registeredAt)
    #expect(s.lastError?.code == .timeout)
    #expect(s.environment == .sandbox)
  }

  @Test("Without a record the environment is the build's")
  func environmentFallsBackToBuild() {
    #expect(Self.make(record: nil, build: .production).environment == .production)
    #expect(Self.make(record: nil, build: .sandbox).environment == .sandbox)
    #expect(Self.make(record: PairingFixtures.record(confirmed: true, environment: .sandbox),
                      build: .production).environment == .sandbox)
  }

  @Test("pendingSync is nil while off and reflects the record otherwise")
  func pendingSyncNilWithoutRecord() {
    let off = Self.make(record: nil)
    #expect(off.pendingSync == nil)
    #expect(off.deviceID == nil)
    #expect(Self.make(record: PairingFixtures.record(confirmed: true)).pendingSync == false)
    #expect(Self.make(record: PairingFixtures.record(confirmed: false)).pendingSync == true)
  }

  @Test("permissionSummary lists the authorization and on/off/n/a tokens")
  func permissionSummaryTokens() {
    #expect(Self.make(record: nil).permissionSummary
            == "authorized · lockScreen on · notificationCenter on · alerts on · timeSensitive off")
    let other = PermissionSnapshot(authorization: .denied, lockScreen: .notSupported, notificationCenter: .disabled,
                                   alertStyle: .disabled, timeSensitive: .notSupported)
    #expect(Self.make(record: nil, permission: other).permissionSummary
            == "denied · lockScreen n/a · notificationCenter off · alerts off · timeSensitive n/a")
    #expect(Self.make(record: nil, permission: nil).permissionSummary == nil)
    let auths: [(PermissionSnapshot.Authorization, String)] = [
      (.notDetermined, "notDetermined"), (.provisional, "provisional"), (.ephemeral, "ephemeral")]
    for (auth, token) in auths {
      var p = Self.granted
      p.authorization = auth
      #expect(Self.make(record: nil, permission: p).permissionSummary?.hasPrefix("\(token) · ") == true)
    }
  }
}
