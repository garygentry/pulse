import Foundation
import MonitoringCore
import PulseKit
import Testing
@testable import Monitoring

/// Holds a preparation until released. Release before the wait registers is remembered.
private actor PreparationGate {
  private var continuation: CheckedContinuation<Void, Never>?
  private var released = false
  private(set) var started = false

  func wait() async {
    started = true
    if released { return }
    await withCheckedContinuation { continuation = $0 }
  }

  func release() {
    released = true
    continuation?.resume()
    continuation = nil
  }
}

/// The current loader data as the chart sees it.
@MainActor
private final class CurrentData {
  var value: HistoryLoader.Data?
  init(_ value: HistoryLoader.Data?) { self.value = value }
}

@MainActor
@Suite("Chart preparation ordering")
struct ChartPreparationOrderingTests {
  let a: HistoryLoader.Data
  let b: HistoryLoader.Data

  init() throws {
    a = .series(try TestPayloads.payload(.targetHistory, as: HistoryPayload.self))
    b = .series(try TestPayloads.payload(.targetHistory, "empty", as: HistoryPayload.self))
  }

  @Test func heldPreparationDiscarded() async {
    #expect(a != b)
    let preparation = ChartPreparation()
    let current = CurrentData(a)
    let gate = PreparationGate()
    let first = Task {
      await preparation.prepare(a, current: { current.value }) { input in
        await gate.wait()
        return PreparedChart(input, alertKey: nil)
      }
    }
    #expect(await settle { await gate.started })
    current.value = b
    await preparation.prepare(b, current: { current.value }) { PreparedChart($0, alertKey: nil) }
    #expect(preparation.prepared?.input == b)
    await gate.release()
    await first.value
    #expect(preparation.prepared?.input == b)
  }

  @Test func cancelledPreparationDiscarded() async {
    let preparation = ChartPreparation()
    let current = CurrentData(a)
    let gate = PreparationGate()
    let task = Task {
      await preparation.prepare(a, current: { current.value }) { input in
        await gate.wait()
        return PreparedChart(input, alertKey: nil)
      }
    }
    #expect(await settle { await gate.started })
    task.cancel()
    await gate.release()
    await task.value
    #expect(preparation.prepared == nil)
  }

  @Test func currentPreparationApplies() async {
    let preparation = ChartPreparation()
    let current = CurrentData(a)
    await preparation.prepare(a, current: { current.value }) { PreparedChart($0, alertKey: nil) }
    #expect(preparation.prepared?.input == a)
    current.value = nil
    await preparation.prepare(nil, current: { current.value }) { PreparedChart($0, alertKey: nil) }
    #expect(preparation.prepared == nil)
  }
}
