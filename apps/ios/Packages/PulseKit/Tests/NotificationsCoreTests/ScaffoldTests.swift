import Foundation
import NotificationsCore
import PulseMock
import Testing

@Suite("NotificationsCore test bundle")
struct ScaffoldTests {
  @Test("The contract fixtures include the push-payload group")
  func pushPayloadFixturesReachable() throws {
    let entries = try FixtureCatalog.entries()
    #expect(entries.contains { $0.operation == "push-payload" }, "no push-payload entry in contract/index.json")
  }
}
