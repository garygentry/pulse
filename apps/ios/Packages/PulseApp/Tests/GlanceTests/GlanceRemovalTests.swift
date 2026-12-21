@testable import ConnectionStore
import Foundation
import GlanceCore
import PulseKit
import PulseTestSupport
import Security
import Testing
@testable import Glance

@MainActor
@Suite("Glance removal", .timeLimit(.minutes(1)))
struct GlanceRemovalTests {
  static let hint = DeviceWriteHintRecord(ack: false, silence: false, denial: "server:capability-false",
                                          at: Date(timeIntervalSince1970: 1_767_225_600))

  @Test("Removing a server deletes both caches, drops it and its hint from the mirror, and reloads every widget")
  func removalCleansUp() async throws {
    let h = try GlanceHarness()
    await h.startStore()
    let lab = h.lab
    let home = h.homeServer
    await h.store.recordHandshake(
      HandshakeRecord(outcome: .known(.compatible), contract: ContractVersion(major: 1, minor: 2),
                      capabilities: ["push", "writes"], at: Self.hint.at, device: Self.hint), for: lab)
    let glance = h.install()
    await glance.start()
    let before = try #require(h.fileMirror())
    #expect(before.servers.map(\.id).contains(GlanceServerKey(lab)))
    #expect(before.writeHints[GlanceServerKey(lab).description] != nil)
    try await h.writeCaches(for: lab)
    try await h.writeCaches(for: home)
    let reloadsBefore = h.reloader.count(.allTimelines)
    let controlsBefore = h.reloader.count(.allControls)

    await h.store.remove(lab)

    #expect(h.store.server(lab) == nil)
    #expect(!h.exists(GroupPaths.cache(.app, server: GlanceServerKey(lab))))
    #expect(!h.exists(GroupPaths.cache(.widget, server: GlanceServerKey(lab))))
    #expect(h.exists(GroupPaths.cache(.app, server: GlanceServerKey(home))))
    #expect(h.exists(GroupPaths.cache(.widget, server: GlanceServerKey(home))))
    let after = try #require(h.fileMirror())
    #expect(after.servers.map(\.id) == [GlanceServerKey(home)])
    #expect(after.writeHints[GlanceServerKey(lab).description] == nil)
    // The participant reloads explicitly, and its publish is a structural change that reloads too.
    #expect(h.reloader.count(.allTimelines) >= reloadsBefore + 2)
    #expect(h.reloader.count(.allControls) >= controlsBefore + 2)
  }

  @Test("A failed removal restores the server in the next publish")
  func failedRemovalRestores() async throws {
    let h = try GlanceHarness()
    await h.startStore()
    let lab = h.lab
    let glance = h.install()
    await glance.start()
    try await h.writeCaches(for: lab)
    // The list commit after the participants fails.
    h.secure.failNext(.write, with: errSecInteractionNotAllowed)

    await h.store.remove(lab)

    #expect(h.store.server(lab) != nil)
    #expect(h.store.lastStoreError != nil)
    // The participant ran: the caches are gone, so widgets show loading rather than zero alerts.
    #expect(!h.exists(GroupPaths.cache(.app, server: GlanceServerKey(lab))))
    #expect(!h.exists(GroupPaths.cache(.widget, server: GlanceServerKey(lab))))
    #expect(await h.eventually { h.fileMirror()?.servers.map(\.id).contains(GlanceServerKey(lab)) == true })
  }

  @Test("A participant overrun is covered by the next publish's orphan sweep")
  func overrunSwept() async throws {
    let clock = TestClock()
    let h = try GlanceHarness(storeClock: clock)
    let holding = HoldingParticipant()
    h.store.register(removalParticipant: holding)
    defer { holding.release() }
    await h.startStore()
    let home = h.homeServer
    let key = GlanceServerKey(home)
    let glance = h.install()
    await glance.start()
    try await h.writeCaches(for: home)

    let removal = Task { @MainActor in await h.store.remove(home) }
    #expect(await h.eventually { holding.isHolding && !h.exists(GroupPaths.cache(.widget, server: key)) })
    // A cache written after Glance's cleanup ran, while the removal is still held open.
    try h.writeWidgetCache(for: home)
    #expect(h.exists(GroupPaths.cache(.widget, server: key)))

    // The deadline passes: the held participant is cancelled and the store removes the server anyway.
    var removed = false
    for _ in 0..<50 where !removed {
      await clock.advance(by: Timing.removalCleanup)
      await h.settle()
      removed = h.store.server(home) == nil
    }
    #expect(removed)
    await removal.value

    #expect(await h.eventually { !h.exists(GroupPaths.cache(.widget, server: key)) })
    #expect(h.fileMirror()?.servers.map(\.id).contains(key) == false)
  }
}
