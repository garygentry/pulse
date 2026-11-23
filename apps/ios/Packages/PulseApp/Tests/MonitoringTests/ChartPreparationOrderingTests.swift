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

  @Test func heldEstateDerivationDiscarded() async throws {
    let typical = try TestPayloads.estate()
    let empty = try TestPayloads.estate("empty")
    #expect(typical != empty)
    let derivation = HeldDerivation<InventoryKey, InventoryDerived>()
    let older = InventoryKey(payload: typical, search: "")
    let newer = InventoryKey(payload: typical, search: "web")
    let current = CurrentKey(older)
    let gate = PreparationGate()
    let first = Task {
      await derivation.derive(older, current: { current.value }) { input in
        await gate.wait()
        return InventoryDerived.make(input)
      }
    }
    #expect(await settle { await gate.started })
    current.value = newer
    await derivation.derive(newer, current: { current.value }) { InventoryDerived.make($0) }
    #expect(derivation.key == newer)
    await gate.release()
    await first.value
    #expect(derivation.key == newer)
    #expect(derivation.value == InventoryDerived.make(newer))

    // A changed store value discards a held findings derivation too.
    let findings = HeldDerivation<FindingsKey, FindingsDerived>()
    let heldFindings = FindingsKey(payload: typical, filter: .none)
    let findingsGate = PreparationGate()
    let currentFindings = CurrentFindingsKey(heldFindings)
    let held = Task {
      await findings.derive(heldFindings, current: { currentFindings.value }) { input in
        await findingsGate.wait()
        return FindingsDerived.make(input)
      }
    }
    #expect(await settle { await findingsGate.started })
    currentFindings.value = FindingsKey(payload: empty, filter: .none)
    await findingsGate.release()
    await held.value
    #expect(findings.value == nil)
    #expect(HeldDerivation<FindingsKey, FindingsDerived>.shouldApply(cancelled: true, derivedFrom: heldFindings,
                                                                    current: heldFindings) == false)
  }
}

extension ChartPreparationOrderingTests {
  @Test func heldLaneTreeDerivationDiscarded() async throws {
    let timeline = try TestPayloads.timeline()
    let older = LaneTreeKey(overview: try TestPayloads.overview(), timeline: timeline)
    let newer = LaneTreeKey(overview: try TestPayloads.overview("empty"), timeline: timeline)
    #expect(older != newer)
    let derivation = HeldDerivation<LaneTreeKey, TimelineDerived>()
    let current = CurrentLaneTreeKey(older)
    let gate = PreparationGate()
    let first = Task {
      await derivation.derive(older, current: { current.value }) { input in
        await gate.wait()
        return TimelineDerived.make(input)
      }
    }
    #expect(await settle { await gate.started })
    current.value = newer
    await derivation.derive(newer, current: { current.value }) { TimelineDerived.make($0) }
    #expect(derivation.key == newer)
    await gate.release()
    await first.value
    #expect(derivation.key == newer)
    #expect(derivation.value == TimelineDerived.make(newer))
    #expect(derivation.value != TimelineDerived.make(older))
  }
}

/// The current lane-tree key as the Timeline sees it.
@MainActor
private final class CurrentLaneTreeKey {
  var value: LaneTreeKey?
  init(_ value: LaneTreeKey?) { self.value = value }
}

/// The current inventory key as the tab sees it.
@MainActor
private final class CurrentKey {
  var value: InventoryKey?
  init(_ value: InventoryKey?) { self.value = value }
}

/// The current findings key as the tab sees it.
@MainActor
private final class CurrentFindingsKey {
  var value: FindingsKey?
  init(_ value: FindingsKey?) { self.value = value }
}
