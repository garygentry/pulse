import Foundation
import Testing
@testable import PulseKit

@Suite("In-memory conditional cache")
struct ConditionalCacheTests {
  @Test("Recording with an ETag stores the value under that ETag verbatim")
  func recordStores() {
    var cache = ConditionalCache()
    cache.record("v1", etag: "W/\"a\"", for: .overview)
    let snap = cache.snapshot(for: .overview, as: String.self)
    #expect(snap?.etag == "W/\"a\"")
    #expect(snap?.value == "v1")
    #expect(cache.count == 1)
  }

  @Test("Recording with no ETag or an empty ETag removes the entry", arguments: [String?.none, ""])
  func recordWithoutETagRemoves(_ etag: String?) {
    var cache = ConditionalCache()
    cache.record("v1", etag: "\"a\"", for: .alerts)
    cache.record("v2", etag: etag, for: .alerts)
    #expect(cache.snapshot(for: .alerts, as: String.self) == nil)
    #expect(cache.count == 0)
  }

  @Test("A snapshot read as the wrong type is treated as absent")
  func typeMismatchIsAbsent() {
    var cache = ConditionalCache()
    cache.record("v1", etag: "\"a\"", for: .estate)
    #expect(cache.snapshot(for: .estate, as: Int.self) == nil)
    #expect(cache.snapshot(for: .estate, as: String.self) != nil)
  }

  @Test("Clear removes only the named view")
  func clearRemoves() {
    var cache = ConditionalCache()
    cache.record("o", etag: "\"o\"", for: .overview)
    cache.record("t", etag: "\"t\"", for: .timeline)
    cache.clear(.overview)
    #expect(cache.snapshot(for: .overview, as: String.self) == nil)
    #expect(cache.snapshot(for: .timeline, as: String.self)?.etag == "\"t\"")
    #expect(cache.count == 1)
  }

  @Test("Views are keyed independently and a new ETag replaces the old one")
  func replaceAndIndependence() {
    var cache = ConditionalCache()
    cache.record("a1", etag: "\"1\"", for: .alerts)
    cache.record("a2", etag: "\"2\"", for: .alerts)
    cache.record("o1", etag: "\"x\"", for: .overview)
    #expect(cache.snapshot(for: .alerts, as: String.self)?.value == "a2")
    #expect(cache.snapshot(for: .alerts, as: String.self)?.etag == "\"2\"")
    #expect(cache.snapshot(for: .overview, as: String.self)?.value == "o1")
    #expect(cache.snapshot(for: .timeline, as: String.self) == nil)
  }
}
