import Foundation
import Testing
import ConnectionStore
@testable import Settings

@MainActor
@Suite("Effective nickname", .timeLimit(.minutes(1)))
struct EffectiveNicknameTests {
  private static let server = SavedServer(
    id: ServerID.make(), baseURL: URL(string: "https://pulse.example.com:8443/sub")!, nickname: "Lab",
    lastHandshake: nil)

  @Test("Whitespace-only becomes the host", arguments: ["", "  ", "\n\t "])
  func blankIsHost(_ proposed: String) {
    #expect(SettingsModel.effectiveNickname(proposed, for: Self.server) == "pulse.example.com")
  }

  @Test("Surrounding whitespace is trimmed")
  func trimmed() {
    #expect(SettingsModel.effectiveNickname(" Lab ", for: Self.server) == "Lab")
    #expect(SettingsModel.effectiveNickname("  Rack 2\n", for: Self.server) == "Rack 2")
  }

  @Test("Inner whitespace is kept")
  func innerKept() {
    #expect(SettingsModel.effectiveNickname("Rack  2", for: Self.server) == "Rack  2")
  }

  @Test("A loopback address uses its host")
  func loopbackHost() {
    let server = SavedServer(id: ServerID.make(), baseURL: URL(string: "https://127.0.0.1:8443")!,
                             nickname: "x", lastHandshake: nil)
    #expect(SettingsModel.effectiveNickname("", for: server) == "127.0.0.1")
  }

  @Test("An unchanged name calls nothing")
  func unchangedNoCall() async {
    // The server was never saved, so any store call would fail and set a failure.
    let store = await SettingsFixtures.store()
    let model = SettingsModel(store: store)
    let gone = SettingsFixtures.stranger()
    await model.commitRename(gone, to: "  \(gone.nickname) ")
    #expect(model.failure == nil)
    #expect(store.lastStoreError == nil)
  }
}
