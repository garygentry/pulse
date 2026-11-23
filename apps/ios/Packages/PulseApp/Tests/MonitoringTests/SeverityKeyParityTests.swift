import AppShell
import Foundation
import MonitoringCore
import Testing

/// MonitoringCore's `SeverityKey` and AppShell's `AlertSeverityKey` are one vocabulary: the screens convert between
/// them by raw value, so the raw sets and the two normalisers must agree.
@Suite("SeverityKey equals the shell's alert-severity key")
struct SeverityKeyParityTests {
  /// Raw severities, including the empty string, case and whitespace variants and unknown words.
  nonisolated static let rawInputs = [
    "critical", "warning", "info", "unknown", "", "Critical", "CRITICAL", " critical", "critical ", "Warning",
    "INFO", "page", "deadman", "none", "é",
  ]

  @Test func rawValueSetsAreEqual() {
    let core = Set(SeverityKey.allCases.map(\.rawValue))
    let shell = Set(AlertSeverityKey.allCases.map(\.rawValue))
    #expect(core == shell)
    #expect(SeverityKey.allCases.count == AlertSeverityKey.allCases.count)
  }

  @Test func conversionIsTotal() throws {
    for key in SeverityKey.allCases {
      let shell = try #require(AlertSeverityKey(rawValue: key.rawValue), "\(key)")
      #expect(shell.rawValue == key.rawValue)
    }
    for key in AlertSeverityKey.allCases {
      #expect(SeverityKey(rawValue: key.rawValue) != nil, "\(key)")
    }
  }

  @Test(arguments: rawInputs)
  func normalisersAgree(_ raw: String) {
    let core = SeverityKey.normalise(raw)
    let shell = StatusTables.alertSeverityKey(raw)
    #expect(core.rawValue == shell.rawValue, "raw \"\(raw)\"")
  }

  @Test func normalisationIsExact() {
    #expect(SeverityKey.normalise("critical") == .critical)
    #expect(SeverityKey.normalise("Critical") == .unknown)
    #expect(SeverityKey.normalise("") == .unknown)
    #expect(StatusTables.alertSeverityKey(" info") == .unknown)
  }
}
