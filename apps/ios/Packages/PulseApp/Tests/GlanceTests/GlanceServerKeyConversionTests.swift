import Foundation
import Testing
import ConnectionStore
import GlanceCore
@testable import Glance

@Suite struct GlanceServerKeyConversionTests {
  @Test("A server id becomes a key with the same UUID")
  func idToKey() {
    let id = ServerID.make()
    let key = GlanceServerKey(id)
    #expect(key.raw == id.raw)
    #expect(key.description == id.description)
  }

  @Test("A key becomes a server id with the same UUID")
  func keyToID() {
    let key = GlanceServerKey(UUID())
    let id = ServerID(key)
    #expect(id.raw == key.raw)
  }

  @Test("The conversions round-trip")
  func roundTrip() {
    let id = ServerID.make()
    #expect(ServerID(GlanceServerKey(id)) == id)
    let key = GlanceServerKey(UUID())
    #expect(GlanceServerKey(ServerID(key)) == key)
  }

  @Test("The failable string initialiser is still reachable beside the key initialiser")
  func stringInitStillResolves() {
    let id = ServerID.make()
    #expect(ServerID(id.description) == id)
    #expect(ServerID("not-a-uuid") == nil)
  }
}
