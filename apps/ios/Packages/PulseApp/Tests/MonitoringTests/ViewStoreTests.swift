import ConnectionStore
import Foundation
import PulseKit
import PulseTestSupport
import Testing
@testable import Monitoring

@MainActor
@Suite("ViewStore")
struct ViewStoreTests {
  let reader = StubReader(baseURL: Fixtures.a.baseURL)
  let typical: TimelinePayload
  let empty: TimelinePayload

  init() throws {
    typical = try TestPayloads.timeline()
    empty = try TestPayloads.timeline("empty")
  }

  private func harness() -> ViewStoreHarness { ViewStoreHarness(reader: reader) }

  @Test("No read before ensureStarted; one after; a second call adds none")
  func lazyStart() async {
    let h = harness()
    let store = h.makeStore()
    await reader.script("timeline", [.success(typical)])
    await drain()
    #expect(await reader.calls.isEmpty)
    #expect(store.phase == .idle)
    #expect(!store.isStarted)

    store.ensureStarted()
    #expect(store.isStarted)
    #expect(store.phase == .loading)
    let applied = await settle { store.value != nil }
    #expect(applied)
    #expect(store.value == typical)
    store.ensureStarted()
    await drain()
    #expect(await reader.calls == ["timeline"])
  }

  @Test("A yield on a started store issues one read; an unstarted store issues none")
  func refetchOnYield() async {
    let h = harness()
    let unstarted = h.makeStore()
    h.context.yield(.timeline)
    await drain()
    #expect(await reader.calls.isEmpty)
    #expect(unstarted.phase == .idle)

    let store = h.makeStore()
    await reader.script("timeline", [.success(typical), .success(empty)])
    store.ensureStarted()
    _ = await settle { store.value == typical }
    h.context.yield(.timeline)
    let second = await settle { store.value == empty }
    #expect(second)
    await drain()
    #expect(await reader.calls.count == 2)
  }

  @Test("Three yields during a held read produce exactly one trailing read")
  func coalescedYields() async {
    let h = harness()
    let store = h.makeStore()
    await reader.script("timeline", [.success(typical), .success(empty), .success(typical)])
    store.ensureStarted()
    _ = await settle { store.value == typical }

    await reader.hold("timeline")
    h.context.yield(.timeline)
    let held = await settle { await reader.waitingCount("timeline") == 1 }
    #expect(held)
    h.context.yield(.timeline)
    await drain()
    h.context.yield(.timeline)
    await drain()
    h.context.yield(.timeline)
    await drain()
    #expect(await reader.calls.count == 2)

    await reader.release("timeline")
    let trailing = await settle { await reader.calls.count == 3 }
    #expect(trailing)
    _ = await settle { h.applied.count == 3 }
    await drain()
    #expect(await reader.calls.count == 3)
    #expect(store.value == typical)
    #expect(h.applied == [typical, empty, typical])
  }

  @Test("A held older read released after a newer applied read is dropped")
  func lateResponseDropped() async {
    let h = harness()
    let store = h.makeStore()
    // The held first read dequeues its result last, so it gets `typical`; the refresh gets `empty`.
    await reader.script("timeline", [.success(empty), .success(typical)])
    await reader.hold("timeline")
    store.ensureStarted()
    _ = await settle { await reader.waitingCount("timeline") == 1 }

    await store.refresh()
    #expect(store.value == empty)
    await reader.release("timeline")
    _ = await settle { await reader.waitingCount("timeline") == 0 }
    await drain()
    #expect(store.value == empty)
    #expect(h.applied == [empty])
  }

  @Test("A response after the active server changed is neither applied nor reported")
  func serverMismatchDrop() async {
    let h = harness()
    let store = h.makeStore()
    await reader.script("timeline", [.success(typical), .failure(.timeout)])
    await reader.hold("timeline")
    store.ensureStarted()
    _ = await settle { await reader.waitingCount("timeline") == 1 }
    h.context.active = Fixtures.b
    await reader.release("timeline")
    _ = await settle { await reader.waitingCount("timeline") == 0 }
    await drain()
    #expect(store.value == nil)
    #expect(store.phase == .loading)
    #expect(h.applied.isEmpty)

    // A failure for the no-longer-active server is dropped too. The guard also refuses new reads, so reactivate
    // the server to issue, then switch away while it is held.
    h.context.active = Fixtures.a
    await reader.hold("timeline")
    let refresh = Task { await store.refresh() }
    _ = await settle { await reader.waitingCount("timeline") == 1 }
    h.context.active = Fixtures.b
    await reader.release("timeline")
    await refresh.value
    #expect(store.lastFailure == nil)
    #expect(h.context.reports.isEmpty)
    #expect(h.context.recorded.isEmpty)
  }

  @Test("A failure keeps the value, sets lastFailure, reports once and records one entry with the screen id")
  func failureKeepsValue() async {
    let h = harness()
    h.screenID = "timeline.test"
    let store = h.makeStore()
    await reader.script("timeline", [.success(typical), .failure(.unreachable(.refused))])
    store.ensureStarted()
    _ = await settle { store.value == typical }
    let loadedAt = store.receivedAt

    await store.refresh()
    #expect(store.value == typical)
    #expect(store.lastFailure == .unreachable(.refused))
    #expect(store.receivedAt == loadedAt)
    #expect(h.context.reports.count == 1)
    #expect(h.context.reports.first?.0 == .unreachable(.refused))
    #expect(h.context.reports.first?.1 == .timeline)
    #expect(h.context.reports.first?.2 == Fixtures.aID)
    #expect(h.context.recorded.count == 1)
    let entry = h.context.recorded.first
    #expect(entry?.screen == "timeline.test")
    #expect(entry?.source == .view(.timeline))
    #expect(entry?.error == .unreachable(.refused))
  }

  @Test("notReady keeps a valueless store loading, and is reported")
  func notReadyKeepsLoading() async {
    let h = harness()
    let store = h.makeStore()
    await reader.script("timeline", [.failure(.notReady)])
    store.ensureStarted()
    let failed = await settle { store.lastFailure != nil }
    #expect(failed)
    #expect(store.lastFailure == .notReady)
    #expect(store.phase == .loading)
    #expect(store.value == nil)
    #expect(h.context.reports.count == 1)
    #expect(h.context.recorded.count == 1)
  }

  @Test("cancelled is silent: no failure, no report, no entry")
  func cancelledSilent() async {
    let h = harness()
    let store = h.makeStore()
    await reader.script("timeline", [.failure(.cancelled)])
    await store.refresh()
    await drain()
    #expect(store.lastFailure == nil)
    #expect(store.phase == .loading)
    #expect(h.context.reports.isEmpty)
    #expect(h.context.recorded.isEmpty)
  }

  @Test("A success makes no store call")
  func noSuccessReport() async {
    let h = harness()
    let store = h.makeStore()
    await reader.script("timeline", [.failure(.timeout), .success(typical)])
    await store.refresh()
    #expect(h.context.reports.count == 1)
    await store.refresh()
    #expect(store.value == typical)
    #expect(store.lastFailure == nil)
    #expect(h.context.reports.count == 1)
    #expect(h.context.recorded.count == 1)
  }

  @Test("An incompatible server issues no read")
  func incompatibleSkips() async {
    let h = harness()
    h.context.state = .incompatible(.updateApp)
    let store = h.makeStore()
    store.ensureStarted()
    h.context.yield(.timeline)
    await store.refresh()
    await drain()
    #expect(await reader.calls.isEmpty)
    #expect(store.phase == .idle)
    #expect(store.isStarted)
  }

  @Test("An equal value updates receivedAt only; onApply is not called")
  func unchangedValueNoApply() async {
    let h = harness()
    let store = h.makeStore()
    await reader.script("timeline", [.success(typical), .success(typical)])
    await store.refresh()
    let first = store.receivedAt
    #expect(first != nil)
    #expect(h.applied.count == 1)

    await h.clock.advance(by: .seconds(5))
    await store.refresh()
    let second = store.receivedAt
    #expect(second != nil)
    #expect(second != first)
    #expect(store.value == typical)
    #expect(h.applied.count == 1)
  }

  @Test("suspend unsubscribes; resume(refetch:) reads once and resubscribes; nothing issues or applies after cancel")
  func suspendResumeCancel() async {
    let h = harness()
    let store = h.makeStore()
    await reader.script("timeline", [.success(typical), .success(empty), .success(typical)])
    store.ensureStarted()
    _ = await settle { store.value == typical }
    #expect(h.context.subscriberCount(.timeline) == 1)

    store.suspend()
    let unsubscribed = await settle { h.context.subscriberCount(.timeline) == 0 }
    #expect(unsubscribed)
    #expect(store.value == typical)
    h.context.yield(.timeline)
    await drain()
    #expect(await reader.calls.count == 1)

    store.resume(refetch: true)
    #expect(h.context.subscriberCount(.timeline) == 1)
    let refetched = await settle { store.value == empty }
    #expect(refetched)
    #expect(await reader.calls.count == 2)

    // A read in flight at cancel time is cancelled and never applies.
    await reader.hold("timeline")
    h.context.yield(.timeline)
    _ = await settle { await reader.waitingCount("timeline") == 1 }
    store.cancel()
    let gone = await settle { h.context.subscriberCount(.timeline) == 0 }
    #expect(gone)
    _ = await settle { await reader.waitingCount("timeline") == 0 }
    h.context.yield(.timeline)
    await store.refresh()
    store.resume(refetch: true)
    store.ensureStarted()
    await drain()
    #expect(await reader.calls.count == 3)
    #expect(store.value == empty)
    #expect(h.applied == [typical, empty])
    #expect(h.context.reports.isEmpty)
  }
}

extension ViewStoreTests {
  @Test("Applied alerts feed the session's detail memory: absent alerts are kept, the oldest evicted past 1024")
  func detailMemoryFed() async throws {
    let context = FakeStoreContext(active: Fixtures.a)
    let reader = StubReader(baseURL: Fixtures.a.baseURL)
    let typicalAlerts = try TestPayloads.alerts()
    let dropped = try #require(typicalAlerts.alerts.first)
    let without = try TestPayloads.edited(.alerts, as: AlertsPayload.self) { object in
      var alerts = try #require(object["alerts"] as? [[String: Any]])
      alerts.removeFirst()
      object["alerts"] = alerts
    }
    let template = try #require(
      (try JSONSerialization.jsonObject(with: TestPayloads.data(.alerts)) as? [String: Any])?["alerts"]
        as? [[String: Any]]).first
    let overflowCount = DetailMemory.maxAlerts + 1
    let overflow = try TestPayloads.edited(.alerts, as: AlertsPayload.self) { object in
      object["alerts"] = (0..<overflowCount).map { index -> [String: Any] in
        var alert = template ?? [:]
        alert["fingerprint"] = String(format: "f%015x", index)
        return alert
      }
    }
    #expect(overflow.alerts.count == 1025)

    await reader.script("overview", [.success(try TestPayloads.overview())])
    await reader.script("alerts", [.success(typicalAlerts), .success(without), .success(overflow)])
    let session = MonitoringSession(server: Fixtures.a, context: context, readerResolver: { reader },
                                    clock: TestClock(), wallClock: { Date(timeIntervalSince1970: 1_795_132_800) })

    await session.alerts.refresh()
    #expect(session.detailMemory.alert(dropped.fingerprint) == dropped)
    await session.alerts.refresh()
    #expect(session.alerts.value == without)
    #expect(!without.alerts.contains { $0.fingerprint == dropped.fingerprint })
    #expect(session.detailMemory.alert(dropped.fingerprint) == dropped)

    await session.alerts.refresh()
    #expect(session.alerts.value == overflow)
    let first = overflow.alerts[0].fingerprint
    let second = overflow.alerts[1].fingerprint
    let last = overflow.alerts[overflowCount - 1].fingerprint
    #expect(session.detailMemory.alert(first) == nil)
    #expect(session.detailMemory.alert(second) != nil)
    #expect(session.detailMemory.alert(last) != nil)
    #expect(session.detailMemory.alert(dropped.fingerprint) == nil)
    _ = await settle { session.overview.value != nil }
    session.cancel()
  }

  @Test("requestedAt is when the applied read was issued, not when its response arrived")
  func requestedAtIsTheIssueTime() async {
    let h = harness()
    let store = h.makeStore()
    #expect(store.requestedAt == nil)
    await reader.script("timeline", [.success(typical)])
    await reader.hold("timeline")
    let issued = h.wallClock()
    store.ensureStarted()
    _ = await settle { await reader.waitingCount("timeline") == 1 }
    await h.clock.advance(by: .seconds(3))
    await reader.release("timeline")
    _ = await settle { store.value != nil }
    #expect(store.requestedAt == issued)
    #expect(store.receivedAt == issued.addingTimeInterval(3))
  }
}
