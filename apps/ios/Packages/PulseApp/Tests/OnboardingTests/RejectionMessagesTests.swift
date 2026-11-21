import ConnectionStore
import Foundation
import PulseKit
import PulseTestSupport
import Testing
@testable import Onboarding

@Suite("RejectionMessages")
struct RejectionMessagesTests {
  static let origins: [AddOrigin] = [.scan, .manualEntry, .external]
  static let refusals: [BaseRefusal] = [.unparseable, .credentials, .notHTTPS, .loopback]
  static let failures: [AddFailure] = [
    .unreachable, .certificateNotTrusted, .nonPulse,
    .serverUnhealthy(.api(code: "NOT_READY", message: "")),
    .serverUnhealthy(.api(code: "CYCLE_BUILD_FAILED", message: "m")),
    .serverUnhealthy(.bundle(kind: "missing", message: "m")),
    .serverUnhealthy(.decoding), .serverUnhealthy(.nonPulse),
  ]

  static var allMessages: [RejectionMessage] {
    LinkRejection.allCases.flatMap { r in origins.map { RejectionMessages.message(for: r, context: $0) } }
      + refusals.map(RejectionMessages.message(for:))
      + failures.map(RejectionMessages.message(for:))
      + [RejectionMessages.saveFailed()]
  }

  static func catalogStrings() throws -> [String: Any] {
    let text = try SourceTree.read("Packages/PulseApp/Sources/Onboarding/Resources/Localizable.xcstrings")
    let json = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    return try #require(json["strings"] as? [String: Any])
  }

  static func englishValue(_ entry: Any?) -> String? {
    guard let entry = entry as? [String: Any],
          let locs = entry["localizations"] as? [String: Any],
          let en = locs["en"] as? [String: Any],
          let unit = en["stringUnit"] as? [String: Any] else { return nil }
    return unit["value"] as? String
  }

  @Test("Ids per case")
  func ids() {
    #expect(RejectionMessages.message(for: .wrongScheme, context: .scan).id == "link.wrongScheme.scan")
    #expect(RejectionMessages.message(for: .wrongScheme, context: .manualEntry).id == "link.wrongScheme")
    #expect(RejectionMessages.message(for: .wrongScheme, context: .external).id == "link.wrongScheme")
    for origin in Self.origins {
      #expect(RejectionMessages.message(for: .unsupportedVersion, context: origin).id == "link.unsupportedVersion")
      #expect(RejectionMessages.message(for: .missingURL, context: origin).id == "link.missingURL")
      #expect(RejectionMessages.message(for: .malformedURL, context: origin).id == "link.malformedURL")
      #expect(RejectionMessages.message(for: .notHTTPS, context: origin).id == "link.notHTTPS")
    }
    #expect(Self.refusals.map { RejectionMessages.message(for: $0).id }
            == ["address.unparseable", "address.credentials", "address.notHTTPS", "address.loopback"])
    #expect(Self.failures.map { RejectionMessages.message(for: $0).id } == [
      "failure.unreachable", "failure.certificate", "failure.nonPulse", "failure.notReady", "failure.unhealthy",
      "failure.bundle", "failure.decoding", "failure.nonPulseReason",
    ])
    #expect(RejectionMessages.saveFailed().id == "save.failed")
  }

  @Test("Every rejection, refusal and failure has a cause and fix in the committed catalog")
  func everyMessageIsInTheCatalog() throws {
    let strings = try Self.catalogStrings()
    for message in Self.allMessages {
      #expect(message.cause.key == "onboarding.\(message.id).cause")
      #expect(message.fix.key == "onboarding.\(message.id).fix")
      for resource in [message.cause, message.fix] {
        let value = Self.englishValue(strings[resource.key])
        #expect(value?.isEmpty == false, "catalog lacks an English value for \(resource.key)")
      }
    }
  }

  @Test("Every message key resolves to a non-empty English value in the module bundle")
  func everyKeyResolvesInTheBundle() {
    let sentinel = "\u{1}missing"
    for message in Self.allMessages {
      for key in [message.cause.key, message.fix.key] {
        let value = OnboardingResources.bundle.localizedString(forKey: key, value: sentinel, table: nil)
        #expect(value != sentinel && !value.isEmpty, "\(key) is not in the built bundle")
      }
      #expect(!String(localized: message.cause).isEmpty)
      #expect(!String(localized: message.fix).isEmpty)
    }
  }

  @Test("Distinct ids have distinct keys; one id always yields the same message")
  func idsAreStable() {
    var byID: [String: RejectionMessage] = [:]
    for message in Self.allMessages {
      if let existing = byID[message.id] { #expect(existing == message) }
      byID[message.id] = message
    }
    #expect(byID.count == 19)
    #expect(Set(byID.values.map(\.cause.key)).count == 19)
  }

  @Test("Screen and camera text keys are in the catalog")
  func screenKeys() throws {
    let strings = try Self.catalogStrings()
    let keys = [
      "camera.notDetermined.title", "camera.notDetermined.body", "camera.notDetermined.action",
      "camera.denied.title", "camera.denied.body", "camera.restricted.title", "camera.restricted.body",
      "camera.unavailable.title", "camera.unavailable.body", "camera.openSettings", "camera.interrupted",
      "camera.failed.body", "camera.failed.action", "onboarding.title", "onboarding.subtitle",
      "onboarding.action.enterAddress", "addServer.title", "common.cancel", "scan.hint", "scan.viewfinder.label",
      "manualEntry.title", "manualEntry.field.label", "manualEntry.field.prompt", "manualEntry.footer",
      "manualEntry.action.continue", "confirm.title.add", "confirm.title.external", "confirm.body.external",
      "confirm.address.label", "confirm.status.new", "confirm.status.saved %@", "confirm.status.active",
      "confirm.action.add", "confirm.action.switch", "confirm.action.continue", "confirm.checking",
      "saveAnyway.title", "saveAnyway.action.save",
    ]
    for key in keys { #expect(Self.englishValue(strings[key])?.isEmpty == false, "missing \(key)") }
  }
}
