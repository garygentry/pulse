@testable import ConnectionStore
import Foundation
import GlanceCore
import PulseKit
import Testing
@testable import Glance

@MainActor
@Suite("GlanceModule install", .timeLimit(.minutes(1)))
struct GlanceModuleInstallTests {
  @Test("Install writes nothing before start(); start() publishes the mirror")
  func noWriteBeforeStart() async throws {
    let h = try GlanceHarness()
    await h.startStore()
    let glance = h.install()
    // Longer than the mirror debounce: nothing observes or writes until start().
    try await Task.sleep(for: .milliseconds(600))
    await h.settle()
    #expect(h.files().isEmpty)
    #expect(glance.mirror.lastPublished == nil)

    await glance.start()
    #expect(h.exists(GroupPaths.mirror))
    let mirror = try #require(h.fileMirror())
    #expect(Set(mirror.servers.map(\.id)) == [GlanceServerKey(h.home), GlanceServerKey(h.lab)])
  }

  @Test("The credential provider is installed before the store starts")
  func providerBeforeStoreStart() async throws {
    let h = try GlanceHarness()
    #expect(h.store.credentialProvider == nil)
    _ = h.install()
    #expect(!h.store.isLoaded)
    #expect(h.store.credentialProvider is HandshakeCredentialBridge)
    await h.startStore()
    #expect(h.store.credentialProvider is HandshakeCredentialBridge)
  }

  @Test("The removal participant is registered exactly once, however often start() runs")
  func participantOnce() async throws {
    let h = try GlanceHarness()
    let before = h.store.participants.count
    let glance = h.install()
    #expect(h.store.participants.count == before + 1)
    #expect(h.store.participants.filter { $0 is GlanceRemovalParticipant }.count == 1)
    await h.startStore()
    await glance.start()
    await glance.start()
    #expect(h.store.participants.filter { $0 is GlanceRemovalParticipant }.count == 1)
  }

  @Test("start() is idempotent, including concurrent calls")
  func startIdempotent() async throws {
    let h = try GlanceHarness()
    await h.startStore()
    let glance = h.install()
    async let first: Void = glance.start()
    async let second: Void = glance.start()
    _ = await (first, second)
    await glance.start()
    try await Task.sleep(for: .milliseconds(600))
    await glance.mirror.settled()
    #expect(glance.mirror.writeCount == 1)
  }

  @Test("storage reports the resolution kind and no errors when writes succeed")
  func storageOK() async throws {
    let h = try GlanceHarness()
    await h.startStore()
    let glance = h.install()
    await glance.start()
    #expect(glance.storage == .ok(resolution: "entitlement", lastMirrorError: nil, lastSnapshotError: nil))
  }

  @Test("storage reports a failed mirror write")
  func storageMirrorError() async throws {
    let h = try GlanceHarness()
    await h.startStore()
    // A regular file where the container directory should be: every write fails.
    let blocked = FileManager.default.temporaryDirectory.appending(path: "glance-blocked-\(UUID().uuidString)")
    try Data().write(to: blocked)
    defer { try? FileManager.default.removeItem(at: blocked) }
    let glance = GlanceModule.install(h.dependencies(), groupStore: GroupStore(resolution: .entitlement(blocked)))
    await glance.start()
    guard case .ok(let kind, let mirrorError, let snapshotError) = glance.storage else {
      Issue.record("expected .ok, got \(glance.storage)")
      return
    }
    #expect(kind == "entitlement")
    #expect(mirrorError != nil)
    #expect(snapshotError == nil)
  }

  @Test("Without an app-group key the storage is unavailable and nothing is written")
  func storageUnavailable() async throws {
    let h = try GlanceHarness()
    await h.startStore()
    let glance = GlanceModule.install(h.dependencies())
    #expect(glance.storage == .unavailable)
    await glance.start()
    #expect(glance.storage == .unavailable)
    #expect(glance.mirror.writeCount == 0)
  }

  @Test("Install sets the monitoring coordinator's alert-detail accessory")
  func installSetsAlertDetailAccessory() async throws {
    let h = try GlanceHarness()
    #expect(h.monitoring.alertDetailAccessory == nil)
    let glance = h.install()
    let installed = try #require(h.monitoring.alertDetailAccessory as? GlanceDetailAccessory)
    #expect(installed === glance.detailAccessory)
  }

  @Test("Install exposes the write coordinator, which sends nothing before start()")
  func installExposesWriteCoordinator() async throws {
    let h = try GlanceHarness()
    await h.startStore()
    let glance = h.install()
    #expect(glance.writes.inFlight.isEmpty)
    #expect(glance.writes.lastWrite == nil)
    #expect(glance.writes.lastRecord == nil)
    await glance.start()
    #expect(glance.writes.lastWrite == nil)
  }
}
