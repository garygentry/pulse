import ConnectionStore
import Foundation
import PulseKit
import Testing
@testable import Monitoring

@MainActor
@Suite("Client resolution")
struct ClientResolutionTests {
  @Test("During activation the previous reader is never used for the new server; the new reader is, after a yield")
  func activationRace() async throws {
    let typical = try TestPayloads.timeline()
    let readerA = StubReader(baseURL: Fixtures.a.baseURL)
    await readerA.script("timeline", [.success(typical)])
    let h = ViewStoreHarness(active: Fixtures.a, reader: readerA)

    let storeA = h.makeStore(server: Fixtures.a)
    storeA.ensureStarted()
    _ = await settle { storeA.value != nil }

    // Active changed; the store's client is still A while it deactivates.
    h.context.active = Fixtures.b
    let storeB = h.makeStore(server: Fixtures.b)
    storeB.ensureStarted()
    await drain()
    #expect(await readerA.calls == ["timeline"])
    #expect(storeB.value == nil)
    #expect(storeB.phase == .idle)

    let readerB = StubReader(baseURL: Fixtures.b.baseURL)
    await readerB.script("timeline", [.success(typical)])
    h.current = readerB
    h.context.yield(.timeline)
    let applied = await settle { storeB.value != nil }
    #expect(applied)
    await drain()
    #expect(await readerB.calls == ["timeline"])
    #expect(await readerA.calls == ["timeline"])
    #expect(storeB.value == typical)
  }

  @Test("A response from a reader that is no longer current is dropped, even with the same base URL")
  func clientIdentity() async throws {
    let typical = try TestPayloads.timeline()
    let first = StubReader(baseURL: Fixtures.a.baseURL)
    let second = StubReader(baseURL: Fixtures.a.baseURL)
    await first.script("timeline", [.success(typical), .failure(.timeout)])
    let h = ViewStoreHarness(active: Fixtures.a, reader: first)
    let store = h.makeStore()

    await first.hold("timeline")
    store.ensureStarted()
    _ = await settle { await first.waitingCount("timeline") == 1 }
    h.current = second
    await first.release("timeline")
    _ = await settle { await first.waitingCount("timeline") == 0 }
    await drain()
    #expect(store.value == nil)
    #expect(store.phase == .loading)
    #expect(h.applied.isEmpty)

    // A failure from the replaced reader is not reported either.
    h.current = first
    await first.hold("timeline")
    let refresh = Task { await store.refresh() }
    _ = await settle { await first.waitingCount("timeline") == 1 }
    h.current = second
    await first.release("timeline")
    await refresh.value
    #expect(store.lastFailure == nil)
    #expect(h.context.reports.isEmpty)
  }

  @Test("Through the coordinator: session B never reads through A; after the resolver swaps and B yields, B applies")
  func activationRaceThroughCoordinator() async throws {
    let typical = try TestPayloads.overview()
    let readerA = StubReader(baseURL: Fixtures.a.baseURL)
    await readerA.script("overview", [.success(typical)])
    let h = CoordinatorHarness(reader: readerA)
    defer { h.tearDown() }

    await h.coordinator.activeServerChanged()
    let sessionA = try #require(h.coordinator.session)
    _ = await settle { sessionA.overview.value != nil }

    // Active changed; the resolver still returns A while it deactivates.
    h.context.active = Fixtures.b
    await h.coordinator.activeServerChanged()
    let sessionB = try #require(h.coordinator.session)
    #expect(sessionB.server == Fixtures.b)
    await drain()
    #expect(await readerA.calls == ["overview"])
    #expect(sessionB.overview.value == nil)

    let readerB = StubReader(baseURL: Fixtures.b.baseURL)
    await readerB.script("overview", [.success(typical)])
    h.box.current = readerB
    h.context.yield(.overview)
    #expect(await settle { sessionB.overview.value != nil })
    await drain()
    #expect(await readerB.calls == ["overview"])
    #expect(await readerA.calls == ["overview"])
    #expect(sessionB.overview.value == typical)
  }
}
