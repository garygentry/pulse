import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("FindingsModel")
struct FindingsModelTests {
  private static func finding(_ severity: String, _ code: String, path: String = "p", file: String = "f.yaml")
    -> [String: Any] {
    ["code": code, "file": file, "fix": "x", "message": "m", "path": path, "severity": severity]
  }

  private static func payload(_ findings: [[String: Any]], state: String = "current") throws -> EstatePayload {
    try EstateBuilders.edited {
      $0["findings"] = [
        "availability": ["lastGoodAt": "2026-01-01T00:00:00.000Z", "message": NSNull(), "source": "rendered-estate",
                         "state": state],
        "value": ["bundleId": "sha256:0", "formatVersion": 2, "findings": findings] as [String: Any],
      ]
    }
  }

  private static var mixed: [[String: Any]] { [
    finding("info", "c1", path: "i1"), finding("warning", "c2", path: "w1"), finding("error", "c1", path: "e1"),
    finding("info", "c3", path: "i2"), finding("warning", "c1", path: "w2"), finding("error", "c2", path: "e2"),
  ] }

  @Test("Error → warning → info, stable within a severity")
  func ordering() throws {
    let model = FindingsModel.make(try Self.payload(Self.mixed), filter: .none)
    #expect(model.rows?.map(\.path) == ["e1", "e2", "w1", "w2", "i1", "i2"])
    #expect(model.totalCount == 6)
    #expect(model.part == .current)
  }

  @Test("An unknown severity (contract fixture) ranks as info")
  func unknownSeverity() throws {
    let payload = try EstateBuilders.fixture("unknown-enum-finding-severity")
    let unknown = try #require(payload.findings.value?.findings.first { $0.severity.known == nil })
    #expect(FindingsModel.rank(unknown.severity) == 2)
    let model = FindingsModel.make(payload, filter: .none)
    #expect(model.rows?.last == unknown)
    let infoOnly = FindingsModel.make(payload, filter: FindingsFilter(severities: [.info]))
    #expect(infoOnly.rows == [unknown])
  }

  @Test("Filter by severity, by raw code, and both")
  func filtering() throws {
    let payload = try Self.payload(Self.mixed + [Self.finding("warning", "future_code", path: "w3")])
    let bySeverity = FindingsModel.make(payload, filter: FindingsFilter(severities: [.error, .info]))
    #expect(bySeverity.rows?.map(\.path) == ["e1", "e2", "i1", "i2"])
    let byCode = FindingsModel.make(payload, filter: FindingsFilter(codes: ["c1", "future_code"]))
    #expect(byCode.rows?.map(\.path) == ["e1", "w2", "w3", "i1"])
    let both = FindingsModel.make(payload, filter: FindingsFilter(severities: [.warning], codes: ["c1"]))
    #expect(both.rows?.map(\.path) == ["w2"])
    #expect(both.totalCount == 7)
    #expect(FindingsFilter(severities: [.warning], codes: ["c1", "c2"]).activeCount == 3)
    #expect(FindingsFilter.none.activeCount == 0)
  }

  @Test("1024 findings may be incomplete; 1023 do not", arguments: [(1023, false), (1024, true)])
  func cap(count: Int, incomplete: Bool) throws {
    let list = (0..<count).map { Self.finding("info", "c", path: "p\($0)") }
    let model = FindingsModel.make(try Self.payload(list), filter: .none)
    #expect(model.mayBeIncomplete == incomplete)
  }

  @Test("Codes are distinct raw codes in first-seen order over the unfiltered findings")
  func codes() throws {
    let payload = try Self.payload(Self.mixed + [Self.finding("info", "future_code")])
    let model = FindingsModel.make(payload, filter: FindingsFilter(severities: [.error]))
    #expect(model.codes == ["c1", "c2", "c3", "future_code"])
  }

  @Test("Location with and without path")
  func location() {
    let withPath = Finding(code: .known(.missingField), file: "estate.yaml", fix: "", message: "",
                           path: "hosts[0].name", severity: .known(.error))
    let withoutPath = Finding(code: OpenEnum(rawValue: "x"), file: "estate.yaml", fix: "", message: "", path: "",
                              severity: .known(.info))
    #expect(FindingsModel.location(withPath) == "estate.yaml · hosts[0].name")
    #expect(FindingsModel.location(withoutPath) == "estate.yaml")
    #expect(FindingsModel.id(withPath) == FindingID(code: "missing_field", file: "estate.yaml", path: "hosts[0].name"))
  }

  @Test("A filter matching nothing is filteredEmpty")
  func filteredEmpty() throws {
    let filter = FindingsFilter(codes: ["nothing"])
    let model = FindingsModel.make(try Self.payload(Self.mixed), filter: filter)
    let state = ContentState.decide(hasValue: model.rows != nil, totalCount: model.totalCount,
                                    visibleCount: model.rows?.count ?? 0, activeFilterCount: filter.activeCount,
                                    part: model.part, reason: .noFindings)
    #expect(state == .filteredEmpty(activeFilterCount: 1))
  }

  @Test("Absent findings: unavailable part, nil rows")
  func absent() throws {
    let payload = try EstateBuilders.edited {
      $0["findings"] = ["availability": ["lastGoodAt": NSNull(), "message": "none", "source": "rendered-estate",
                                         "state": "current"], "value": NSNull()]
    }
    let model = FindingsModel.make(payload, filter: .none)
    #expect(model.rows == nil)
    #expect(model.part == .unavailable(lastGoodAt: nil, message: "none"))
    #expect(model.codes.isEmpty)
  }
}
