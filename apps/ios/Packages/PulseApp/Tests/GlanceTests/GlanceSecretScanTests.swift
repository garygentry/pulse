@testable import ConnectionStore
import Foundation
import GlanceCore
import PulseKit
import PulseTestSupport
import Testing
@testable import Glance
@testable import Notifications

/// No secret ever reaches the app-group container or the saved server list. The push server's credential is the
/// public 43-character placeholder; after install, start, a mirror publish, snapshot writes and a recorded hint,
/// every file under the temporary container is read back and scanned.
@MainActor
@Suite("Glance secret scan", .timeLimit(.minutes(1)))
struct GlanceSecretScanTests {
  static let forbidden = [GlanceHarness.credential, "Bearer", "X-Pulse-Device", String(repeating: "0", count: 64), key.rawValue]
  static let key = IdempotencyKey(validating: String(repeating: "K", count: 32))!

  @Test("No file in the container, and no saved-list byte, holds the credential or a header name")
  func noSecretInContainer() async throws {
    let h = try GlanceHarness()
    let glance = h.install()
    await h.startStore()
    let home = h.homeServer

    // Home becomes the push server with a saved pairing holding the placeholder credential.
    let credential = try #require(DeviceCredential(validating: GlanceHarness.credential))
    try PairingStore(attachments: h.store.attachments).saveNewPairing(
      credential: credential,
      record: .fresh(deviceID: DeviceID(validating: "dev_AAAAAAAAAAA")!, displayName: "iPhone",
                     environment: .sandbox),
      for: home)
    let at = Date()
    await h.store.recordHandshake(
      HandshakeRecord(outcome: .known(.compatible), contract: ContractVersion(major: 1, minor: 2),
                      capabilities: ["push", "writes", "live-activity"], at: at,
                      device: DeviceWriteHintRecord(ack: true, silence: true, denial: nil, at: at)), for: home)
    h.notifications.identity.update(DeviceIdentity(
      server: home, deviceID: DeviceID(validating: "dev_AAAAAAAAAAA")!, displayName: "iPhone", status: .on,
      environment: .sandbox, lastRefreshAt: nil))
    #expect(h.notifications.identity.credential(for: home)?.revealForAuthorization() == GlanceHarness.credential)

    await glance.start()
    await glance.mirror.publishNow()
    try await h.writeCaches(for: home)
    // A follow and a write, so an activity token and an idempotency key exist to leak. They come before
    // the refusal below, which would stop the write before its key is used.
    h.activities.immediateToken = Data(repeating: 0, count: 32)
    _ = await glance.liveActivities.follow(WriteFixtures.alert(), silences: [], on: home)
    #expect(h.activities.requests.count == 1)
    let outcome = await glance.writes.perform(.ack(note: nil),
                                              on: AlertWriteTarget(server: home, fingerprint: WriteFixtures.fingerprint,
                                                                   alertName: "ExampleHostDown"),
                                              key: Self.key, deadline: glance.writes.deadline(), origin: .detail)
    switch outcome {
    case .notPermitted, .invalid, .alreadyInFlight: Issue.record("the write was not sent: \(outcome)")
    default: break
    }

    #expect(await glance.hints.record(.refused(.server(.deviceUnauthorized)), on: home))
    // The hint change republishes the mirror (debounced).
    #expect(await h.eventually { h.fileMirror()?.writeHints[GlanceServerKey(home).description] != nil })
    await glance.mirror.settled()

    await glance.mirror.publishFollows([
      MirroredFollow(server: GlanceServerKey(home), fingerprint: WriteFixtures.fingerprint, activityID: "activity-1",
                     startedAt: Date(), lastUpdateAt: nil),
    ])

    let files = h.files()
    #expect(files.contains(GroupPaths.mirror))
    #expect(files.contains(GroupPaths.follows))
    #expect(files.contains(GroupPaths.cache(.app, server: GlanceServerKey(home))))
    #expect(files.contains(GroupPaths.cache(.widget, server: GlanceServerKey(home))))
    for relative in files {
      let data = try Data(contentsOf: h.container.appending(path: relative))
      let text = String(decoding: data, as: UTF8.self)
      for secret in Self.forbidden {
        #expect(!text.contains(secret), "\(relative) contains a forbidden string")
      }
    }

    let saved = try #require(h.secure.snapshot()[ServerListRecord.account])
    #expect(!String(decoding: saved, as: UTF8.self).contains(GlanceHarness.credential))
    #expect(saved.range(of: Data(GlanceHarness.credential.utf8)) == nil)
  }

  /// Stored or computed properties, locals and constants whose name says they hold a secret.
  static func secretNames(in text: String) -> [String] {
    let name = /\b(?:var|let)\s+(\w*(?:credential|token|secret|idempotency|retryKey)\w*)/.ignoresCase()
    return text.split(separator: "\n").filter { !$0.drop(while: \.isWhitespace).hasPrefix("//") }
      .flatMap { $0.matches(of: name).map { String($0.1) } }
  }

  @Test("No shared glance type has a field named after a credential, token, secret or key")
  func noSecretFieldInSharedTypes() throws {
    var files = try SourceTree.swiftFiles(under: "Packages/PulseKit/Sources/GlanceCore")
    #expect(files.count >= 16)
    let attributes = "Packages/PulseApp/Sources/GlanceWidgetsUI/LiveActivity/AlertActivityAttributes.swift"
    files.append((attributes, try SourceTree.read(attributes)))
    for file in files {
      #expect(Self.secretNames(in: file.text) == [], "\(file.path)")
    }
  }

  @Test("The field scan reports a seeded field and ignores comments and enum cases")
  func fieldScanCanFail() {
    let sample = """
      public var activityToken: String
      let deviceCredential = ""; private let clientSecret: Data
      // var token: String
      case credentialNotReceived
      """
    #expect(Self.secretNames(in: sample) == ["activityToken", "deviceCredential", "clientSecret"])
  }
}
