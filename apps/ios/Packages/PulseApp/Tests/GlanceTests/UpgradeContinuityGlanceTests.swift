@testable import ConnectionStore
import Foundation
import PulseKit
import Testing
@testable import Glance

@MainActor
@Suite("Upgrade continuity with Glance installed", .timeLimit(.minutes(1)))
struct UpgradeContinuityGlanceTests {
  static let credential = Data(GlanceHarness.credential.utf8)
  static let pairing = Data(#"{"deviceID":"dev_AAAAAAAAAAA","server":"https://pulse.example.com"}"#.utf8)

  @Test("Push attachments seeded before the upgrade stay readable after install and start")
  func pushAttachmentsReadable() async throws {
    var seededHome: ServerID?
    let h = try GlanceHarness { secure, home, _ in
      seededHome = home
      try? secure.write(Self.credential, account: "attachments/\(home)/push/credential")
      try? secure.write(Self.pairing, account: "attachments/\(home)/push/pairing")
    }
    let home = try #require(seededHome)
    let glance = h.install()
    await h.startStore()
    await glance.start()

    #expect(h.store.servers.map(\.id).contains(home))
    #expect(try h.store.attachments.get("credential", namespace: "push", server: home) == Self.credential)
    #expect(try h.store.attachments.get("pairing", namespace: "push", server: home) == Self.pairing)
    let fresh = ServerAttachmentStore(secureStore: h.secure)
    #expect(try fresh.get("credential", namespace: "push", server: home) == Self.credential)
    #expect(try fresh.get("pairing", namespace: "push", server: home) == Self.pairing)
    #expect(h.secure.snapshot()["attachments/\(home)/push/credential"] == Self.credential)
  }
}
