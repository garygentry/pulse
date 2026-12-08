import Foundation
import Notifications
import PulseMock
import Testing

@Suite("Notifications test bundle")
struct ModuleScaffoldTests {
  @Test("The contract fixtures include the push pairing and device groups")
  func pushFixturesReachable() throws {
    let operations = Set(try FixtureCatalog.entries().map(\.operation))
    #expect(operations.contains { $0.contains("/api/push/pairings/redeem") }, "no pairing-redeem fixture")
    #expect(operations.contains { $0.contains("/api/push/device") }, "no device fixture")
  }
}
