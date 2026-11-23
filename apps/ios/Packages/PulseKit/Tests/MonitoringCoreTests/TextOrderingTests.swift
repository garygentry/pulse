import Foundation
import Testing
@testable import MonitoringCore

@Suite("TextOrdering")
struct TextOrderingTests {
  @Test("Numeric runs compare by value") func numeric() {
    #expect(TextOrdering.compare("host2", "host10") == .orderedAscending)
    #expect(TextOrdering.areInIncreasingOrder("host2", "host10"))
    #expect(!TextOrdering.areInIncreasingOrder("host10", "host2"))
  }

  @Test("A collator tie breaks on UTF-16 code units") func codeUnitTieBreak() {
    #expect(TextOrdering.compare("Web01", "web01") == .orderedAscending)
    #expect(TextOrdering.compare("web01", "Web01") == .orderedDescending)
    #expect(TextOrdering.codeUnitCompare("W", "w") == .orderedAscending)
  }

  @Test("Empty strings") func empty() {
    #expect(TextOrdering.compare("", "") == .orderedSame)
    #expect(TextOrdering.compare("", "a") == .orderedAscending)
    #expect(TextOrdering.compare("a", "") == .orderedDescending)
  }

  @Test("Only identical strings are the same") func identical() {
    #expect(TextOrdering.compare("svc:web01/api", "svc:web01/api") == .orderedSame)
    #expect(TextOrdering.compare("é", "e") == .orderedDescending)
  }
}
