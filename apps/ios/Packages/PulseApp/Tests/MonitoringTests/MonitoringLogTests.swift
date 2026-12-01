import Foundation
import PulseKit
import Testing
@testable import Monitoring

@Suite("MonitoringLog")
struct MonitoringLogTests {
  struct NameCase: Sendable, CustomTestStringConvertible {
    let error: PulseError
    let name: String
    var testDescription: String { name }
  }

  static let cases: [NameCase] = [
    .init(error: .unreachable(.dns), name: "unreachable"),
    .init(error: .timeout, name: "timeout"),
    .init(error: .certificateUntrusted, name: "certificateUntrusted"),
    .init(error: .nonPulse(.unauthorized(status: 401)), name: "nonPulse"),
    .init(error: .notReady, name: "notReady"),
    .init(error: .server(status: 503, code: .known(.historyOverloaded), message: "busy at https://pulse.example.com",
                         retryAfter: .seconds(1)), name: "server"),
    .init(error: .bundle(kind: .known(.missing), message: "no bundle"), name: "bundle"),
    .init(error: .decoding(DecodingDiagnostics(operation: .overview, codingPath: "hosts[0]", kind: "typeMismatch")),
          name: "decoding"),
    .init(error: .incompatible(.serverTooOld), name: "incompatible"),
    .init(error: .cancelled, name: "cancelled"),
  ]

  @Test("monitoringCaseName is the value-free case name", arguments: cases)
  func caseName(_ testCase: NameCase) {
    #expect(testCase.error.monitoringCaseName == testCase.name)
  }

  @Test("The ten case names are distinct")
  func namesAreDistinct() {
    let names = Set(Self.cases.map(\.error.monitoringCaseName))
    #expect(names.count == 10)
  }
}

@Suite("MonitoringTiming")
struct MonitoringTimingTests {
  @Test("The timing constants")
  func constants() {
    #expect(MonitoringTiming.historyRefresh == .seconds(60))
    #expect(MonitoringTiming.routeIntentHold == .seconds(10))
    #expect(MonitoringTiming.overloadedRetryFloor == .seconds(1))
    #expect(MonitoringTiming.selectionHighlight == .seconds(2))
    #expect(MonitoringTiming.timelineNowTick == .seconds(60))
  }
}
