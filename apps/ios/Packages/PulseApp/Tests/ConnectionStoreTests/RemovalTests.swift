import Foundation
import PulseKit
import PulseTestSupport
import Security
import Synchronization
import Testing
@testable import ConnectionStore

/// Removal with participants: cleanup, the bounded race, re-activation, and the re-entry guard's predicate.
@Suite(.timeLimit(.minutes(1))) struct RemovalTests {
  typealias F = RegistryFixtures

  // MARK: Participants

  /// Finishes at once, recording the server and whether it (and a task it spawns) sees the participant context.
  final class PromptParticipant: ServerRemovalParticipant {
    struct Call: Sendable, Equatable {
      let server: ServerID
      let inParticipant: Bool
      let spawnedInParticipant: Bool
      let contextServer: ServerID?
    }
    let calls = Recorder<Call>()

    func prepareForRemoval(of server: ServerID) async {
      let spawned = await Task { RemovalContext.isInParticipant }.value
      calls.append(Call(
        server: server, inParticipant: RemovalContext.isInParticipant, spawnedInParticipant: spawned,
        contextServer: RemovalContext.server))
    }
  }

  /// Ignores cancellation and never returns until `release()`; records that it was cancelled.
  final class StubbornParticipant: ServerRemovalParticipant {
    private struct State {
      var started = false
      var cancelled = false
      var released = false
      var continuation: CheckedContinuation<Void, Never>?
    }
    private let state = Mutex(State())

    var started: Bool { state.withLock { $0.started } }
    var cancelled: Bool { state.withLock { $0.cancelled } }

    func prepareForRemoval(of server: ServerID) async {
      await withTaskCancellationHandler {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
          let resumeNow = state.withLock { s -> Bool in
            s.started = true
            if s.released { return true }
            s.continuation = cont
            return false
          }
          if resumeNow { cont.resume() }
        }
      } onCancel: {
        state.withLock { $0.cancelled = true }  // ignored: keeps waiting
      }
    }

    /// Lets the participant return (test cleanup).
    func release() {
      let cont = state.withLock { s -> CheckedContinuation<Void, Never>? in
        s.released = true
        defer { s.continuation = nil }
        return s.continuation
      }
      cont?.resume()
    }
  }

  // MARK: Cleanup

  @Test("two prompt participants: no stragglers, attachments deleted, server gone")
  func promptParticipants() async throws {
    let store = InMemorySecureStore()
    let registry = await F.registry(store)
    let attachments = ServerAttachmentStore(secureStore: store)
    let keep = try await F.add(1, to: registry)
    let gone = try await F.add(2, to: registry)
    try attachments.set(Data([1]), for: "device", namespace: "push", server: gone)
    try attachments.set(Data([2]), for: "token", namespace: "glance", server: gone)
    try attachments.set(Data([3]), for: "device", namespace: "push", server: keep)
    let p1 = PromptParticipant(), p2 = PromptParticipant()
    let clock = TestClock()

    let result = try await registry.remove(gone, participants: [p1, p2], clock: clock)

    #expect(result.stragglers == 0)
    #expect(result.attachmentFailures == 0)
    #expect(result.snapshot.servers.map(\.id) == [keep])
    #expect(result.snapshot.recency == [keep])
    #expect(result.snapshot.activeID == keep)
    for participant in [p1, p2] {
      #expect(participant.calls.values.map(\.server) == [gone])
    }
    #expect(store.snapshot().keys.filter { $0.hasPrefix("attachments/") } == ["attachments/\(keep)/push/device"])
    #expect(try F.persisted(store)?.servers.map(\.id) == [keep])
    #expect(clock.sleeperCount == 0)  // the deadline sleeper was cancelled
  }

  @Test("removal with no participants completes without waiting on the clock")
  func noParticipants() async throws {
    let registry = await F.registry()
    let a = try await F.add(1, to: registry)
    let clock = TestClock()
    let result = try await registry.remove(a, participants: [], clock: clock)
    #expect(result.stragglers == 0)
    #expect(result.snapshot.servers.isEmpty)
    #expect(clock.sleeperCount == 0)
  }

  @Test("attachment delete failures are counted and removal still completes")
  func attachmentFailuresCounted() async throws {
    let store = InMemorySecureStore()
    let registry = await F.registry(store)
    let a = try await F.add(1, to: registry)
    try ServerAttachmentStore(secureStore: store).set(Data([1]), for: "k", namespace: "push", server: a)
    store.failNext(.delete, with: errSecIO)
    let result = try await registry.remove(a, participants: [], clock: TestClock())
    #expect(result.attachmentFailures == 1)
    #expect(result.snapshot.servers.isEmpty)
  }

  // MARK: The race

  @Test("a participant that ignores cancellation is cut off at the 5 s deadline and cancelled, not awaited")
  func stubbornParticipantHitsDeadline() async throws {
    let registry = await F.registry()
    let a = try await F.add(1, to: registry)
    let stubborn = StubbornParticipant(), prompt = PromptParticipant()
    let clock = TestClock()
    defer { stubborn.release() }

    let removal = Task { try await registry.remove(a, participants: [stubborn, prompt], clock: clock) }
    #expect(await clock.waitForSleepers(1))
    #expect(clock.nextDeadline == clock.now.advanced(by: Timing.removalCleanup))
    #expect(await settle { stubborn.started && prompt.calls.values.count == 1 })

    await clock.advance(by: .seconds(4))
    #expect(!stubborn.cancelled)
    await clock.advance(by: .seconds(1))
    let result = try await removal.value

    #expect(result.stragglers == 1)
    #expect(result.snapshot.servers.isEmpty)
    #expect(stubborn.cancelled)
  }

  @Test("a mutation issued during a removal waits for it in the lane")
  func mutationQueuesBehindRemoval() async throws {
    let registry = await F.registry()
    let a = try await F.add(1, to: registry)
    let b = try await F.add(2, to: registry)
    let stubborn = StubbornParticipant()
    let clock = TestClock()
    defer { stubborn.release() }
    let done = Recorder<String>()

    let removal = Task {
      let result = try await registry.remove(b, participants: [stubborn], clock: clock)
      done.append("remove")
      return result
    }
    #expect(await clock.waitForSleepers(1))
    let rename = Task {
      let snapshot = try await registry.rename(a, to: "Alpha")
      done.append("rename")
      return snapshot
    }
    for _ in 0..<500 { await Task.yield() }
    #expect(done.values.isEmpty)

    await clock.advance(by: Timing.removalCleanup)
    let removed = try await removal.value
    let renamed = try await rename.value
    #expect(done.values == ["remove", "rename"])
    #expect(renamed.revision == removed.snapshot.revision + 1)
    #expect(renamed.servers.map(\.nickname) == ["Alpha"])
  }

  @Test("RaceState resolves exactly once, whichever side comes first")
  func raceStateResolvesOnce() async {
    let finishedFirst = RaceState(count: 2)
    finishedFirst.participantFinished(0)
    finishedFirst.participantFinished(0)  // a repeat does not count twice
    #expect(finishedFirst.unfinished() == [1])
    finishedFirst.participantFinished(1)
    finishedFirst.deadlineElapsed()  // too late: no-op
    let outcome = await withCheckedContinuation { finishedFirst.install($0) }  // installed after resolution
    #expect(outcome == .allFinished)

    let deadlineFirst = RaceState(count: 1)
    let waiter = Task { await withCheckedContinuation { deadlineFirst.install($0) } }
    for _ in 0..<100 { await Task.yield() }  // usually lets the waiter install first; either order is valid
    deadlineFirst.deadlineElapsed()
    deadlineFirst.participantFinished(0)
    #expect(await waiter.value == .deadline)
    #expect(deadlineFirst.resolvedOutcome == .deadline)
  }

  @Test("RemovalRace.run returns 0 at once for no participants")
  func raceWithoutParticipants() async {
    let clock = TestClock()
    #expect(await RemovalRace.run(participants: [], server: RecordFixtures.id(1), clock: clock) == 0)
    #expect(clock.sleeperCount == 0)
  }

  // MARK: Re-activation

  @Test("removing the active server activates the most recently active remaining one")
  func removeActive() async throws {
    let registry = await F.registry()
    let a = try await F.add(1, to: registry)
    let b = try await F.add(2, to: registry)
    let c = try await F.add(3, to: registry)
    _ = try await registry.switchTo(a)  // recency [a, c, b]
    let result = try await registry.remove(a, participants: [], clock: TestClock())
    #expect(result.snapshot.activeID == c)
    #expect(result.snapshot.recency == [c, b])
  }

  @Test("removing a non-active server leaves the active one")
  func removeInactive() async throws {
    let registry = await F.registry()
    let a = try await F.add(1, to: registry)
    let b = try await F.add(2, to: registry)
    let result = try await registry.remove(a, participants: [], clock: TestClock())
    #expect(result.snapshot.activeID == b)
    #expect(result.snapshot.recency == [b])
  }

  @Test("removing the last server leaves no active server")
  func removeLast() async throws {
    let store = InMemorySecureStore()
    let registry = await F.registry(store)
    let a = try await F.add(1, to: registry)
    let result = try await registry.remove(a, participants: [], clock: TestClock())
    #expect(result.snapshot.servers.isEmpty)
    #expect(result.snapshot.activeID == nil)
    #expect(try F.persisted(store) == .empty)
  }

  // MARK: Failures

  @Test("removing an unknown id throws unknownServer and runs no participant")
  func removeUnknown() async throws {
    let registry = await F.registry()
    _ = try await F.add(1, to: registry)
    let participant = PromptParticipant()
    let ghost = RecordFixtures.id(77)
    await #expect(throws: StoreError.unknownServer(ghost)) {
      try await registry.remove(ghost, participants: [participant], clock: TestClock())
    }
    #expect(participant.calls.values.isEmpty)
  }

  @Test("a failed list write keeps the server saved after participants ran")
  func removeWriteFails() async throws {
    let store = InMemorySecureStore()
    let registry = await F.registry(store)
    let a = try await F.add(1, to: registry)
    let participant = PromptParticipant()
    store.failNext(.write, with: errSecIO)
    await #expect(throws: StoreError.keychain(errSecIO)) {
      try await registry.remove(a, participants: [participant], clock: TestClock())
    }
    #expect(participant.calls.values.count == 1)
    #expect(try F.persisted(store)?.servers.map(\.id) == [a])
    #expect(try await registry.switchTo(a).servers.map(\.id) == [a])  // memory unchanged too
    // A retry succeeds.
    #expect(try await registry.remove(a, participants: [], clock: TestClock()).snapshot.servers.isEmpty)
  }

  // MARK: Re-entry guard

  @Test("isInParticipant is true inside a participant and in a task it spawns, false outside")
  func reentryGuardPredicate() async throws {
    #expect(!RemovalContext.isInParticipant)
    #expect(RemovalContext.server == nil)
    let registry = await F.registry()
    let a = try await F.add(1, to: registry)
    let participant = PromptParticipant()
    _ = try await registry.remove(a, participants: [participant], clock: TestClock())
    let call = try #require(participant.calls.values.first)
    #expect(call.inParticipant)
    #expect(call.spawnedInParticipant)
    #expect(call.contextServer == a)
    #expect(!RemovalContext.isInParticipant)
    // Not set in lane jobs or other tasks after the removal either.
    #expect(await Task { RemovalContext.isInParticipant }.value == false)
  }

  @Test("the guard is a no-op outside a participant")
  func reentryGuardOutside() {
    RemovalContext.assertNotInParticipant("test")  // would trap in Debug if the predicate were wrong
  }
}
