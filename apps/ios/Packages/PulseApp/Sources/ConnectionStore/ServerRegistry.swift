import Foundation
import OSLog
import PulseKit

// MARK: - Mutation results

/// Result of adding a server (called by Onboarding's add pipeline).
public enum AddServerOutcome: Sendable, Equatable {
  /// Saved; the new id.
  case saved(ServerID)
  /// The normalised address matches a saved server; offer to switch to it.
  case alreadySaved(ServerID)
}

/// An immutable view of the list after one committed mutation, published to `ConnectionStore`.
struct RegistrySnapshot: Sendable, Equatable {
  /// Strictly increasing per committed mutation; `ConnectionStore` ignores a snapshot whose revision is not newer
  /// than the last one it applied.
  let revision: UInt64
  let servers: [SavedServer]
  let activeID: ServerID?
  let recency: [ServerID]
}

/// What `load()` found.
enum RegistryLoadResult: Sendable, Equatable {
  case loaded(RegistrySnapshot)
  /// The record failed to decode; the store starts empty.
  case corrupt(RegistrySnapshot)
  /// The Keychain could not be read; writes are blocked until a later `load()` succeeds.
  case unavailable(StoreError, RegistrySnapshot)

  /// The snapshot the store starts from.
  var snapshot: RegistrySnapshot {
    switch self {
    case .loaded(let s), .corrupt(let s), .unavailable(_, let s): s
    }
  }
}

/// What a removal did.
struct RemovalResult: Sendable, Equatable {
  let snapshot: RegistrySnapshot
  /// Participants that had not finished at the deadline (cancelled, not awaited).
  let stragglers: Int
  /// Attachment accounts that could not be deleted (logged; removal still completed).
  let attachmentFailures: Int
}

// MARK: - ServerRegistry

/// Owns the saved-server list and every Keychain write to it.
///
/// Concurrency: an `actor` for its state; every mutation is submitted to `lane` from the caller's isolation (the public
/// methods are `nonisolated(nonsending)`, so the enqueue happens on the caller's actor before any suspension) and runs
/// as one lane job, so mutations are applied one at a time and in call order. The `perform…` methods are called only
/// from lane jobs.
actor ServerRegistry {
  private let secureStore: any SecureStore
  private let attachments: ServerAttachmentStore
  private let lane = SerialLane()
  private let logger = Logger.pulse(.store)
  private var record: ServerListRecord = .empty
  private var revision: UInt64 = 0
  private var writeBlock: StoreError?

  init(secureStore: any SecureStore, attachments: ServerAttachmentStore) {
    self.secureStore = secureStore
    self.attachments = attachments
  }

  /// Reads `servers.v1`. Runs as a lane job. Safe to call again (foreground retry after `.unavailable`).
  nonisolated(nonsending) func load() async -> RegistryLoadResult {
    await lane.run { () async -> RegistryLoadResult in
      await self.performLoad()
    }
  }

  /// Adds a server, or reports the existing one.
  nonisolated(nonsending) func add(
    baseURL: URL, nickname: String?, handshake: HandshakeRecord?, activate: Bool
  ) async throws(StoreError) -> (outcome: AddServerOutcome, snapshot: RegistrySnapshot) {
    RemovalContext.assertNotInParticipant("add")
    let (outcome, snapshot) = try await lane.run { () async throws(StoreError) -> AddedServer in
      let (outcome, snapshot) = try await self.performAdd(
        baseURL: baseURL, nickname: nickname, handshake: handshake, activate: activate)
      return AddedServer(outcome: outcome, snapshot: snapshot)
    }.pair
    return (outcome, snapshot)
  }

  /// Renames; an empty or whitespace-only name reverts to the host.
  nonisolated(nonsending) func rename(
    _ id: ServerID, to nickname: String
  ) async throws(StoreError) -> RegistrySnapshot {
    RemovalContext.assertNotInParticipant("rename")
    return try await lane.run { () async throws(StoreError) -> RegistrySnapshot in
      try await self.performRename(id, to: nickname)
    }
  }

  /// Makes `id` active and moves it to the front of `recency`.
  nonisolated(nonsending) func switchTo(
    _ id: ServerID
  ) async throws(StoreError) -> RegistrySnapshot {
    RemovalContext.assertNotInParticipant("switchTo")
    return try await lane.run { () async throws(StoreError) -> RegistrySnapshot in
      try await self.performSwitch(id)
    }
  }

  /// Persists the latest handshake result for `id`.
  nonisolated(nonsending) func recordHandshake(
    _ record: HandshakeRecord, for id: ServerID
  ) async throws(StoreError) -> RegistrySnapshot {
    RemovalContext.assertNotInParticipant("recordHandshake")
    return try await lane.run { () async throws(StoreError) -> RegistrySnapshot in
      try await self.performRecordHandshake(record, for: id)
    }
  }

  /// Runs participants, deletes attachments, removes `id`, re-activates.
  nonisolated(nonsending) func remove(
    _ id: ServerID, participants: [any ServerRemovalParticipant], clock: any Clock<Duration>
  ) async throws(StoreError) -> RemovalResult {
    RemovalContext.assertNotInParticipant("remove")
    return try await lane.run { () async throws(StoreError) -> RemovalResult in
      try await self.performRemove(id, participants: participants, clock: clock)
    }
  }

  #if DEBUG
  /// Deletes `servers.v1` and every `attachments/` account, clears `writeBlock`, resets `record` to `.empty` and
  /// bumps `revision`. Runs no participants. Runs as a lane job; safe before `load()`.
  nonisolated(nonsending) func debugResetAll() async throws(StoreError) -> RegistrySnapshot {
    RemovalContext.assertNotInParticipant("debugResetAll")
    return try await lane.run { () async throws(StoreError) -> RegistrySnapshot in
      try await self.performDebugResetAll()
    }
  }
  #endif

  // MARK: Lane-only bodies

  private func performLoad() -> RegistryLoadResult {
    let load = ServerListRecord.load(from: secureStore, logger: logger)
    record = load.record
    revision += 1
    switch load {
    case .loaded:
      writeBlock = nil
      return .loaded(snapshot)
    case .corrupt:
      writeBlock = nil
      return .corrupt(snapshot)
    case .unavailable(let error):
      writeBlock = error
      return .unavailable(error, snapshot)
    }
  }

  private func performAdd(baseURL: URL, nickname: String?, handshake: HandshakeRecord?, activate: Bool)
    throws(StoreError) -> (AddServerOutcome, RegistrySnapshot)
  {
    if let existing = record.id(matching: baseURL) {
      logMutation("add", server: existing, result: "alreadySaved")
      return (.alreadySaved(existing), snapshot)
    }
    let id = ServerID.make()
    var next = record
    next.servers.append(SavedServer(
      id: id, baseURL: baseURL, nickname: Self.defaultNickname(baseURL, nickname), lastHandshake: handshake))
    if activate || next.activeID == nil {
      next.activeID = id
      next.recency.insert(id, at: 0)
    } else {
      next.recency.append(id)
    }
    let committed = try logged("add", server: id) { () throws(StoreError) in try commit(next) }
    return (.saved(id), committed)
  }

  private func performRename(_ id: ServerID, to nickname: String) throws(StoreError) -> RegistrySnapshot {
    try logged("rename", server: id) { () throws(StoreError) -> RegistrySnapshot in
      guard let index = record.servers.firstIndex(where: { $0.id == id }) else { throw .unknownServer(id) }
      let name = Self.defaultNickname(record.servers[index].baseURL, nickname)
      guard name != record.servers[index].nickname else { return snapshot }
      var next = record
      next.servers[index].nickname = name
      return try commit(next)
    }
  }

  private func performSwitch(_ id: ServerID) throws(StoreError) -> RegistrySnapshot {
    try logged("switch", server: id) { () throws(StoreError) -> RegistrySnapshot in
      guard record.servers.contains(where: { $0.id == id }) else { throw .unknownServer(id) }
      guard record.activeID != id else { return snapshot }
      var next = record
      next.activeID = id
      next.recency.removeAll { $0 == id }
      next.recency.insert(id, at: 0)
      return try commit(next)
    }
  }

  private func performRecordHandshake(_ handshake: HandshakeRecord, for id: ServerID)
    throws(StoreError) -> RegistrySnapshot
  {
    guard let index = record.servers.firstIndex(where: { $0.id == id }) else {
      // A server removed while its handshake was in flight; the caller ignores this.
      logger.debug("store.mutation op=recordHandshake server=\(id, privacy: .public) result=unknownServer")
      throw .unknownServer(id)
    }
    return try logged("recordHandshake", server: id) { () throws(StoreError) -> RegistrySnapshot in
      var next = record
      next.servers[index].lastHandshake = handshake
      return try commit(next)
    }
  }

  private func performRemove(_ id: ServerID, participants: [any ServerRemovalParticipant], clock: any Clock<Duration>)
    async throws(StoreError) -> RemovalResult
  {
    guard record.servers.contains(where: { $0.id == id }) else {
      logMutation("remove", server: id, error: .unknownServer(id))
      throw .unknownServer(id)
    }
    if let writeBlock {
      // The list could not be read; nothing would be committed, so do not run cleanup either.
      logMutation("remove", server: id, error: writeBlock)
      throw writeBlock
    }

    let started = ContinuousClock.now
    let stragglers = await RemovalRace.run(participants: participants, server: id, clock: clock)
    let elapsed = started.duration(to: .now)
    let elapsedMs = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
    logger.log(
      "store.removal-cleanup server=\(id, privacy: .public) participants=\(participants.count, privacy: .public) timedOut=\(stragglers, privacy: .public) elapsedMs=\(elapsedMs, privacy: .public)"
    )

    let attachmentFailures = attachments.removeAll(for: id, logger: logger)

    var next = record
    next.servers.removeAll { $0.id == id }
    next.recency.removeAll { $0 == id }
    if next.activeID == id { next.activeID = next.recency.first }

    let committed = try logged("remove", server: id) { () throws(StoreError) in try commit(next) }
    return RemovalResult(snapshot: committed, stragglers: stragglers, attachmentFailures: attachmentFailures)
  }

  #if DEBUG
  private func performDebugResetAll() throws(StoreError) -> RegistrySnapshot {
    try secureStore.delete(account: ServerListRecord.account)
    for account in try secureStore.accounts(withPrefix: ServerListRecord.attachmentPrefix) {
      try secureStore.delete(account: account)
    }
    writeBlock = nil
    record = .empty
    revision += 1
    logger.log("store.mutation op=debugResetAll result=ok")
    return snapshot
  }
  #endif

  /// Throws `writeBlock` if set; otherwise encodes and writes `servers.v1`, bumps `revision`, swaps `record`.
  private func commit(_ next: ServerListRecord) throws(StoreError) -> RegistrySnapshot {
    if let writeBlock { throw writeBlock }
    try secureStore.write(try next.encoded(), account: ServerListRecord.account)
    revision += 1
    record = next
    return snapshot
  }

  // MARK: Helpers

  private var snapshot: RegistrySnapshot {
    RegistrySnapshot(revision: revision, servers: record.servers, activeID: record.activeID, recency: record.recency)
  }

  /// The trimmed `nickname` when non-empty, else the host (or the whole address when it has none).
  static func defaultNickname(_ baseURL: URL, _ nickname: String?) -> String {
    let trimmed = nickname?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return trimmed.isEmpty ? (baseURL.host() ?? baseURL.absoluteString) : trimmed
  }

  /// Runs `body`, logging `store.mutation` with its outcome.
  private func logged<T>(
    _ op: StaticString, server: ServerID, _ body: () throws(StoreError) -> T
  ) throws(StoreError) -> T {
    do {
      let value = try body()
      logMutation(op, server: server, result: "ok")
      return value
    } catch {
      logMutation(op, server: server, error: error)
      throw error
    }
  }

  private func logMutation(_ op: StaticString, server: ServerID, result: String) {
    let op = String(describing: op)
    logger.log(
      "store.mutation op=\(op, privacy: .public) server=\(server, privacy: .public) result=\(result, privacy: .public)")
  }

  private func logMutation(_ op: StaticString, server: ServerID, error: StoreError) {
    let op = String(describing: op)
    let status: String
    let name: String
    switch error {
    case .keychain(let s): name = "keychain"; status = String(s)
    case .corruptRecord: name = "corruptRecord"; status = "none"
    case .unknownServer: name = "unknownServer"; status = "none"
    case .invalidAttachmentKey: name = "invalidAttachmentKey"; status = "none"
    }
    logger.error(
      "store.mutation op=\(op, privacy: .public) server=\(server, privacy: .public) result=failed error=\(name, privacy: .public) osStatus=\(status, privacy: .public)"
    )
  }
}

/// A `Sendable` carrier for `add`'s tuple result through the lane.
private struct AddedServer: Sendable {
  let outcome: AddServerOutcome
  let snapshot: RegistrySnapshot
  var pair: (AddServerOutcome, RegistrySnapshot) { (outcome, snapshot) }
}

// MARK: - Removal race

/// Runs removal participants concurrently, bounded by a deadline.
///
/// A `TaskGroup` is not used: it cannot return until every child finishes, and cancellation is cooperative, so one
/// participant that ignores cancellation would block removal forever.
enum RemovalRace {
  /// Which side won.
  enum Outcome: Sendable, Equatable { case allFinished, deadline }

  /// Starts one unstructured `Task` per participant, then waits for whichever comes first: every participant
  /// finishing, or `clock.sleep(for: deadline)`. Stragglers are cancelled and **not awaited**.
  ///
  /// Not cancellable from outside: once removal has started it completes.
  /// - Returns: the number of stragglers (0 when `.allFinished`).
  static func run(
    participants: [any ServerRemovalParticipant], server: ServerID,
    clock: any Clock<Duration>, deadline: Duration = Timing.removalCleanup
  ) async -> Int {
    guard !participants.isEmpty else { return 0 }
    let state = RaceState(count: participants.count)
    let tasks: [Task<Void, Never>] = participants.enumerated().map { index, participant in
      Task {
        await RemovalContext.$server.withValue(server) {
          await participant.prepareForRemoval(of: server)
        }
        state.participantFinished(index)
      }
    }
    let sleeper = Task {
      do { try await clock.sleep(for: deadline) } catch { return }  // cancelled: the other side won
      state.deadlineElapsed()
    }
    let outcome = await withCheckedContinuation { state.install($0) }
    sleeper.cancel()
    guard outcome == .deadline else { return 0 }
    let stragglers = state.unfinished()
    for index in stragglers { tasks[index].cancel() }  // cancelled, never awaited
    return stragglers.count
  }
}

/// Lock-protected race bookkeeping. The continuation is resumed exactly once, by whichever side resolves first.
/// `@unchecked Sendable` is sound: every stored property is guarded by `lock`.
final class RaceState: @unchecked Sendable {
  private let lock = NSLock()
  private var finished: [Bool]
  private var remaining: Int
  private var outcome: RemovalRace.Outcome?
  private var continuation: CheckedContinuation<RemovalRace.Outcome, Never>?

  init(count: Int) {
    finished = Array(repeating: false, count: count)
    remaining = count
  }

  /// Marks participant `index` done; resolves `.allFinished` when none remain.
  func participantFinished(_ index: Int) {
    let done: Bool = lock.withLock {
      guard !finished[index] else { return false }
      finished[index] = true
      remaining -= 1
      return remaining == 0
    }
    if done { resolve(.allFinished) }
  }

  /// Resolves `.deadline` (no-op if already resolved).
  func deadlineElapsed() {
    resolve(.deadline)
  }

  /// Installs the waiting continuation; resumes it at once if the race already resolved.
  func install(_ continuation: CheckedContinuation<RemovalRace.Outcome, Never>) {
    let resolved: RemovalRace.Outcome? = lock.withLock {
      if let outcome { return outcome }
      self.continuation = continuation
      return nil
    }
    if let resolved { continuation.resume(returning: resolved) }
  }

  /// Indices of participants that have not finished.
  func unfinished() -> [Int] {
    lock.withLock { finished.indices.filter { !finished[$0] } }
  }

  /// The outcome, once resolved.
  var resolvedOutcome: RemovalRace.Outcome? {
    lock.withLock { outcome }
  }

  /// Sets `outcome` if unset, takes the continuation out under the lock, resumes it outside the lock.
  private func resolve(_ outcome: RemovalRace.Outcome) {
    let waiting: CheckedContinuation<RemovalRace.Outcome, Never>? = lock.withLock {
      guard self.outcome == nil else { return nil }
      self.outcome = outcome
      defer { continuation = nil }
      return continuation
    }
    waiting?.resume(returning: outcome)
  }
}

// MARK: - Re-entry guard

/// The server a removal participant is running for, set only inside `RemovalRace` participant tasks.
enum RemovalContext {
  @TaskLocal static var server: ServerID?

  /// `true` when called from inside a removal participant (directly or from a task it spawned).
  static var isInParticipant: Bool { server != nil }

  /// Called at the top of every `ServerRegistry` and `ConnectionStore` mutation. In Debug it fails an assertion when
  /// `isInParticipant` (that call would wait behind the removal job in the FIFO lane until the deadline).
  /// In Release it logs `removal.participant.reentry` at `.fault` and proceeds; the call is queued after the removal.
  static func assertNotInParticipant(_ operation: StaticString) {
    guard let server else { return }
    let op = String(describing: operation)
    Logger.pulse(.store).fault(
      "removal.participant.reentry op=\(op, privacy: .public) server=\(server, privacy: .public)")
    #if DEBUG
    assertionFailure("\(op) was called from inside a removal participant; it would wait behind the removal")
    #endif
  }
}
