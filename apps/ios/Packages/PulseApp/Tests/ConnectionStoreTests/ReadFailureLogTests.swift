import Foundation
import PulseKit
import Testing
@testable import ConnectionStore

@MainActor
@Suite("ReadFailureLog")
struct ReadFailureLogTests {
  nonisolated static let serverA = ServerID(raw: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!)
  nonisolated static let serverB = ServerID(raw: UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!)
  nonisolated static let base = Date(timeIntervalSince1970: 1_795_132_800)

  /// Non-active servers to record for: none active, or a different one active.
  nonisolated static let nonActive: [ServerID?] = [nil, serverB]

  private func entry(_ source: ReadFailureLog.Source, _ error: PulseError = .timeout, at offset: TimeInterval = 0,
                     screen: String = "overview") -> ReadFailureLog.Entry {
    .init(source: source, screen: screen, error: error, at: Self.base.addingTimeInterval(offset))
  }

  private func log(active: ServerID? = serverA) -> ReadFailureLog {
    let log = ReadFailureLog()
    log.noteActiveServer(active)
    return log
  }

  @Test("Source keys are view.<raw> and history.<key>")
  func sourceKeys() {
    #expect(ReadFailureLog.Source.view(.alerts).key == "view.alerts")
    #expect(ReadFailureLog.Source.history("host.cpu.utilization").key == "history.host.cpu.utilization")
    #expect(ReadFailureLog.capacity == 32)
  }

  @Test("record is ignored with no active server or for a different server", arguments: nonActive)
  func ignoresNonActive(active: ServerID?) {
    let log = log(active: active)
    log.record(entry(.view(.overview)), server: Self.serverA)
    #expect(log.latest.isEmpty)
  }

  @Test("The latest entry per source wins; view and history sources are distinct")
  func keepsLatestPerSource() {
    let log = log()
    log.record(entry(.view(.alerts), .timeout, at: 0), server: Self.serverA)
    log.record(entry(.view(.alerts), .notReady, at: 5), server: Self.serverA)
    log.record(entry(.history("alerts"), .timeout, at: 1), server: Self.serverA)
    #expect(log.latest.count == 2)
    #expect(log.latest[.view(.alerts)]?.error == .notReady)
    #expect(log.latest[.history("alerts")]?.error == .timeout)
  }

  @Test("A cancelled entry is dropped")
  func ignoresCancelled() {
    let log = log()
    log.record(entry(.view(.overview), .cancelled), server: Self.serverA)
    #expect(log.latest.isEmpty)
    log.record(entry(.view(.overview), .timeout), server: Self.serverA)
    log.record(entry(.view(.overview), .cancelled, at: 9), server: Self.serverA)
    #expect(log.latest[.view(.overview)]?.error == .timeout)
  }

  @Test("33 distinct sources keep 32, evicting the oldest")
  func capacityEvictsOldest() {
    let log = log()
    for i in 0..<33 {
      log.record(entry(.history("q\(i)"), at: TimeInterval(i)), server: Self.serverA)
    }
    #expect(log.latest.count == ReadFailureLog.capacity)
    #expect(log.latest[.history("q0")] == nil)
    #expect(log.latest[.history("q1")] != nil)
    #expect(log.latest[.history("q32")] != nil)
    // Replacing an existing source at capacity evicts nothing.
    log.record(entry(.history("q1"), .notReady, at: 100), server: Self.serverA)
    #expect(log.latest.count == ReadFailureLog.capacity)
    #expect(log.latest[.history("q2")] != nil)
  }

  @Test("The same id keeps the entries; a new id or nil clears them")
  func noteActiveServerClears() {
    let log = log()
    log.record(entry(.view(.overview)), server: Self.serverA)
    log.noteActiveServer(Self.serverA)
    #expect(log.latest.count == 1)
    #expect(log.activeServer == Self.serverA)
    log.noteActiveServer(Self.serverB)
    #expect(log.latest.isEmpty)
    #expect(log.activeServer == Self.serverB)
    log.record(entry(.view(.overview)), server: Self.serverB)
    log.noteActiveServer(nil)
    #expect(log.latest.isEmpty)
    #expect(log.activeServer == nil)
    log.noteActiveServer(Self.serverA)
    log.record(entry(.view(.estate)), server: Self.serverA)
    #expect(log.latest.count == 1)
  }

  @Test("newestFirst sorts by at descending with a key tiebreak")
  func newestFirstOrdering() {
    let log = log()
    log.record(entry(.view(.timeline), at: 10), server: Self.serverA)
    log.record(entry(.history("checks"), at: 20), server: Self.serverA)
    log.record(entry(.view(.alerts), at: 20), server: Self.serverA)
    log.record(entry(.history("alerts"), at: 20), server: Self.serverA)
    log.record(entry(.view(.overview), at: 30), server: Self.serverA)
    let keys = log.newestFirst.map(\.source.key)
    #expect(keys == ["view.overview", "history.alerts", "history.checks", "view.alerts", "view.timeline"])
  }
}
