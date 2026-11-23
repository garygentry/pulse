import Foundation
import PulseKit
import Testing
@testable import Monitoring

@Suite("Declared-versus-scraped row ids")
struct DeclaredRowIDTests {
  static func row(_ id: String, target: String? = "192.0.2.10:9100", job: String? = "node",
                  state: DeclaredScrapeState = .missing, message: String = "m") -> DeclaredScrapeComparison {
    DeclaredScrapeComparison(drilldownId: id, health: nil, job: job, message: message, scrapeTarget: target,
                             state: .known(state))
  }

  @Test func exactDuplicatesCountOccurrences() {
    let rows = [Self.row("host:a"), Self.row("host:a", message: "other"), Self.row("host:b"), Self.row("host:a")]
    let ids = DeclaredRowID.ids(for: rows)
    #expect(ids.map(\.occurrence) == [0, 1, 0, 2])
    #expect(Set(ids).count == rows.count)
    #expect(Set(ids.map(\.anchor)).count == rows.count)
  }

  @Test func fieldsDistinguishRows() {
    let rows = [Self.row("host:a"), Self.row("host:a", target: nil), Self.row("host:a", job: nil),
                Self.row("host:a", state: .unexpected)]
    let ids = DeclaredRowID.ids(for: rows)
    #expect(ids.allSatisfy { $0.occurrence == 0 })
    #expect(Set(ids).count == rows.count)
  }

  @Test func stableAcrossIdenticalInputs() {
    let rows = (0..<50).map { Self.row("host:\($0 % 7)") }
    let first = DeclaredRowID.ids(for: rows)
    let second = DeclaredRowID.ids(for: rows)
    #expect(first == second)
  }

  @Test func linearOver4096Rows() {
    let duplicates = Array(repeating: Self.row("host:a"), count: 4096)
    let distinct = (0..<4096).map { Self.row("host:\($0)") }
    var ids: [DeclaredRowID] = []
    let elapsed = ContinuousClock().measure {
      ids = DeclaredRowID.ids(for: duplicates) + DeclaredRowID.ids(for: distinct)
    }
    #expect(ids.count == 8192)
    #expect(Set(ids).count == 8192)
    #expect(ids[4095].occurrence == 4095)
    // A quadratic scan would take seconds here; one dictionary pass takes milliseconds.
    #expect(elapsed < .milliseconds(500), "took \(elapsed)")
  }
}
