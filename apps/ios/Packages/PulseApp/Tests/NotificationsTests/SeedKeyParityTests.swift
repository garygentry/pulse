#if DEBUG
import NotificationsCore
import Testing
@testable import Notifications

@Suite("SeedKeyParity")
struct SeedKeyParityTests {
  @Test("knownKeys equals the identifierKey of every NotificationStatus case")
  func knownKeysMatchIdentifierKeys() {
    let keys = Set(NotificationStatusFixtures.allStatuses.map(\.identifierKey))
    #expect(keys.count == 9)
    #expect(NotificationsDebugSeed.knownKeys == keys)
  }
}
#endif
