import ConnectionStore
import Foundation
import PulseKit
import Testing
@testable import Monitoring

// MARK: - StubReader

/// A scripted reader. Each operation pops the next scripted result; a held operation waits for `release`.
///
/// Op names recorded in `calls`: `overview`, `alerts`, `estate`, `timeline`,
/// `targetHistory:<query raw>:<range raw|none>`, `alertHistory:<range|none>`, `checkHistory:<endpoint>:<range|none>`,
/// `estateHistory:<query raw>:<range|none>`. An unscripted call records an `Issue` naming the op and throws.
actor StubReader: MonitoringReader {
  nonisolated let baseURL: URL

  /// Recorded calls in order. A call is recorded before it waits on a hold.
  private(set) var calls: [String] = []
  private var scripted: [String: [Result<any Sendable, PulseError>]] = [:]
  /// Pending holds per op: each makes one future call wait.
  private var holds: [String: Int] = [:]
  /// Calls waiting on a hold, oldest first per op.
  private var waiters: [String: [(id: UInt64, continuation: CheckedContinuation<Bool, Never>)]] = [:]
  /// Waiter ids cancelled before their continuation was registered.
  private var cancelledEarly: Set<UInt64> = []
  private var nextWaiterID: UInt64 = 0

  init(baseURL: URL) { self.baseURL = baseURL }

  /// Appends `results` to `op`'s queue.
  func script(_ op: String, _ results: [Result<any Sendable, PulseError>]) {
    scripted[op, default: []].append(contentsOf: results)
  }

  /// The next `op` call suspends until `release(op)`; task cancellation resumes it with `.cancelled`.
  func hold(_ op: String) { holds[op, default: 0] += 1 }

  /// Resumes the oldest waiting `op` call, or drops one pending hold when nothing waits yet.
  func release(_ op: String) {
    if var queue = waiters[op], !queue.isEmpty {
      let waiter = queue.removeFirst()
      waiters[op] = queue
      waiter.continuation.resume(returning: true)
    } else if let count = holds[op], count > 0 {
      holds[op] = count - 1
    }
  }

  /// How many `op` calls are suspended on a hold right now.
  func waitingCount(_ op: String) -> Int { waiters[op]?.count ?? 0 }

  /// The number of recorded calls named `op`.
  func count(_ op: String) -> Int { calls.filter { $0 == op }.count }

  // MARK: MonitoringReader

  func overview() async throws(PulseError) -> OverviewSnapshotV2 { try await next("overview") }
  func alerts() async throws(PulseError) -> AlertsPayload { try await next("alerts") }
  func estate() async throws(PulseError) -> EstatePayload { try await next("estate") }
  func timeline() async throws(PulseError) -> TimelinePayload { try await next("timeline") }

  func targetHistory(drilldownID: String, query: OpenEnum<TargetQueryID>, range: RangeID?)
    async throws(PulseError) -> HistoryPayload {
    try await next("targetHistory:\(query.rawValue):\(Self.name(range))")
  }

  func alertHistory(range: RangeID?) async throws(PulseError) -> IntervalHistoryPayload {
    try await next("alertHistory:\(Self.name(range))")
  }

  func checkHistory(endpoint: String, range: RangeID?) async throws(PulseError) -> EndpointHistoryPayload {
    try await next("checkHistory:\(endpoint):\(Self.name(range))")
  }

  func estateHistory(_ query: OpenEnum<EstateQueryID>, range: RangeID?) async throws(PulseError) -> HistoryPayload {
    try await next("estateHistory:\(query.rawValue):\(Self.name(range))")
  }

  // MARK: Internals

  private static func name(_ range: RangeID?) -> String { range?.rawValue ?? "none" }

  private func next<Value: Sendable>(_ op: String) async throws(PulseError) -> Value {
    calls.append(op)
    if let count = holds[op], count > 0 {
      holds[op] = count - 1
      let released = await waitForRelease(op)
      if !released || Task.isCancelled { throw .cancelled }
    }
    guard var queue = scripted[op], !queue.isEmpty else {
      Issue.record("StubReader: unscripted call \(op)")
      throw .unreachable(.noRoute)
    }
    let result = queue.removeFirst()
    scripted[op] = queue
    switch result {
    case .failure(let error):
      throw error
    case .success(let value):
      guard let value = value as? Value else {
        Issue.record("StubReader: \(op) scripted a \(type(of: value)), expected \(Value.self)")
        throw .unreachable(.noRoute)
      }
      return value
    }
  }

  /// `true` when released, `false` when the waiting task was cancelled.
  private func waitForRelease(_ op: String) async -> Bool {
    nextWaiterID += 1
    let id = nextWaiterID
    return await withTaskCancellationHandler {
      await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
        if cancelledEarly.remove(id) != nil {
          continuation.resume(returning: false)
        } else {
          waiters[op, default: []].append((id, continuation))
        }
      }
    } onCancel: {
      Task { await self.cancelWaiter(id, op: op) }
    }
  }

  private func cancelWaiter(_ id: UInt64, op: String) {
    if var queue = waiters[op], let index = queue.firstIndex(where: { $0.id == id }) {
      let waiter = queue.remove(at: index)
      waiters[op] = queue
      waiter.continuation.resume(returning: false)
    } else {
      cancelledEarly.insert(id)
    }
  }
}

// MARK: - FakeStoreContext

/// A scripted `MonitoringStoreContext`.
@MainActor
final class FakeStoreContext: MonitoringStoreContext {
  var active: SavedServer?
  var state: ConnectionState? = .live(lastHeard: .init(timeIntervalSince1970: 1_795_132_800))
  private(set) var reports: [(PulseError, ViewKind, ServerID)] = []
  private(set) var recorded: [ReadFailureLog.Entry] = []
  private var subscribers: [ViewKind: [UUID: AsyncStream<Void>.Continuation]] = [:]

  init(active: SavedServer? = nil) { self.active = active }

  /// Registers the continuation synchronously, so a yield right after this call is not missed.
  func identityChanged(_ view: ViewKind) -> AsyncStream<Void> {
    let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    let key = UUID()
    subscribers[view, default: [:]][key] = continuation
    continuation.onTermination = { [weak self] _ in
      Task { @MainActor in self?.subscribers[view]?[key] = nil }
    }
    return stream
  }

  func reportReadFailure(_ error: PulseError, view: ViewKind, server: ServerID) {
    reports.append((error, view, server))
  }

  func recordReadFailure(_ entry: ReadFailureLog.Entry, server: ServerID) {
    recorded.append(entry)
  }

  /// Yields once to every live subscriber of `view`.
  func yield(_ view: ViewKind) {
    for continuation in (subscribers[view] ?? [:]).values { continuation.yield() }
  }

  /// Live subscribers of `view`. Drops after a stream terminates (the removal hops to the main actor).
  func subscriberCount(_ view: ViewKind) -> Int { subscribers[view]?.count ?? 0 }
}

// MARK: - Fixtures

/// Two saved servers, copied from the AppShell router test fixtures.
enum Fixtures {
  static let aID = ServerID("11111111-2222-3333-4444-555555555555")!
  static let bID = ServerID("66666666-7777-8888-9999-AAAAAAAAAAAA")!
  static let a = SavedServer(id: aID, baseURL: normalised("https://pulse.example.com"), nickname: "Home lab",
                             lastHandshake: nil)
  static let b = SavedServer(id: bID, baseURL: normalised("https://pulse-b.example.com"), nickname: "Office",
                             lastHandshake: nil)

  /// Saved addresses are always normalised.
  static func normalised(_ raw: String) -> URL {
    guard case .success(let url) = AddressNormaliser.normaliseBase(raw) else { fatalError("fixture address") }
    return url
  }
}

/// Yields until `condition` holds or `limit` yields pass. Returns whether it held.
@discardableResult
func settle(isolation: isolated (any Actor)? = #isolation, limit: Int = 1_000,
            _ condition: () async -> Bool) async -> Bool {
  for _ in 0..<limit {
    if await condition() { return true }
    await Task.yield()
  }
  return await condition()
}
