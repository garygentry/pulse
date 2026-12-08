import Foundation
import NotificationsCore
import PulseKit
import Testing
@testable import Notifications

@Suite("NotificationsPlatform")
struct NotificationsPlatformTests {
  @Test("resolveEnvironment maps known strings and rejects anything else without trapping")
  func resolveEnvironment() {
    #expect(NotificationsPlatform.resolveEnvironment("sandbox") == .sandbox)
    #expect(NotificationsPlatform.resolveEnvironment("production") == .production)
    #expect(NotificationsPlatform.resolveEnvironment(nil) == nil)
    #expect(NotificationsPlatform.resolveEnvironment("other") == nil)
    #expect(NotificationsPlatform.resolveEnvironment(42) == nil)
  }

  @Test("buildEnvironment returns a valid Info value unchanged")
  func buildEnvironmentValid() {
    #expect(NotificationsPlatform.buildEnvironment("sandbox") == .sandbox)
    #expect(NotificationsPlatform.buildEnvironment("production") == .production)
  }

  @Test("The background task identifier is the bundle id plus .push-refresh")
  func backgroundTaskIdentifier() {
    #expect(NotificationsPlatform.backgroundTaskIdentifier(bundleID: "com.example.pulse")
      == "com.example.pulse.push-refresh")
  }

  @Test("Duration.pushSeconds converts seconds and fractions")
  func pushSeconds() {
    #expect(Duration.seconds(5).pushSeconds == 5)
    #expect(Duration.milliseconds(1500).pushSeconds == 1.5)
  }

  @Test("tokenSuffix keeps the last six characters, or none")
  func tokenSuffix() {
    #expect(PushLog.tokenSuffix("00000000abcdef") == "abcdef")
    #expect(PushLog.tokenSuffix(nil) == "none")
  }

  @Test("Outcome log names")
  func logNames() {
    #expect(RegistrationOutcome.ok.logName == "ok")
    #expect(RegistrationOutcome.revoked.logName == "revoked")
    #expect(RegistrationOutcome.capabilityLost.logName == "capabilityLost")
    #expect(RegistrationOutcome.transient(.apnsUnavailable).logName == "transient.apnsUnavailable")
    #expect(RedeemOutcome.tokenRefused.logName == "tokenRefused")
  }
}
