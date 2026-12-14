import ConnectionStore
import Foundation
import OSLog
import PulseKit

// MARK: - Value types

/// Where an add request came from.
public enum AddSource: Sendable {
  /// A validated connect link (scan, manual entry or external open). Extras go to the broker.
  case link(ConnectLink, origin: AddOrigin)
  /// A normalised bare address from manual entry.
  case base(URL)
  #if DEBUG
  /// A loopback mock address from the debug mock-server launch argument. Skips link validation and confirmation.
  case debugMock(URL)
  #endif
}

/// How a link reached onboarding.
public enum AddOrigin: Sendable, Hashable { case scan, manualEntry, external }

/// What the add pipeline did, for the UI to present.
public enum AddResult: Sendable, Equatable {
  /// Saved and activated: after a compatible handshake, or after the operator chose "Save anyway".
  case added(ServerID)
  /// Saved and activated; shows the incompatible state.
  case addedIncompatible(ServerID, IncompatibleSide)
  /// The address is already saved; the UI offers a switch.
  case duplicate(ServerID)
  /// The handshake failed; the UI offers "Save anyway" or "Cancel". `failure` names the reason.
  case needsDecision(AddFailure)
  /// The operator cancelled.
  case cancelled
  /// A bare address was refused before any request.
  case refused(BaseRefusal)
  /// The store could not persist the server.
  case saveFailed(StoreError)
}

/// A handshake failure during add.
public enum AddFailure: Sendable, Equatable {
  case unreachable
  case certificateNotTrusted
  case nonPulse
  case serverUnhealthy(UnhealthyReason)
}

// MARK: - Probe

/// Fetches a candidate server's session for the add handshake. A protocol so tests and the release guard can
/// substitute a fake without a network.
public protocol ServerProbe: Sendable {
  /// `GET /api/session` against `baseURL`, announcing `ContractRequirement.current`.
  /// Bounded by `Timing.sessionTimeout` inside `PulseClient`.
  func session(at baseURL: URL) async throws(PulseError) -> SessionPayload
}

/// The production probe: a throwaway `PulseClient` per call, built by `ConnectionStore.makeClient(for:)` so the
/// probe uses the store's transport policy (HTTPS only in Release).
public struct PulseServerProbe: ServerProbe {
  private let store: ConnectionStore

  /// - Parameter store: the app's store; only `makeClient(for:)` is used.
  public init(store: ConnectionStore) { self.store = store }

  /// `try await store.makeClient(for: baseURL).session(announcing: .current)`.
  public func session(at baseURL: URL) async throws(PulseError) -> SessionPayload {
    let client = await store.makeClient(for: baseURL)
    return try await client.session(announcing: .current)
  }
}

// MARK: - Store seam

/// The slice of `ConnectionStore` the add pipeline uses. Internal to Onboarding; a test fake conforms to it.
@MainActor
protocol AddServerStore: AnyObject {
  /// The saved list in display order.
  var servers: [SavedServer] { get }
  /// The active server.
  var active: SavedServer? { get }

  /// Saves `baseURL` (already normalised) with `lastHandshake = handshake`, optionally activating it. Returns
  /// `.alreadySaved(id)` with nothing changed when the address is already saved.
  func add(baseURL: URL, nickname: String?, handshake: HandshakeRecord?, activate: Bool)
    async throws(StoreError) -> AddServerOutcome

  /// Makes `id` active. A no-op for the active server. Non-throwing: a failure sets `lastStoreError`.
  func switchTo(_ id: ServerID) async
}

extension ConnectionStore: AddServerStore {}

// MARK: - Pipeline

/// Validates, de-duplicates, handshakes and saves a server.
///
/// Concurrency domain: `@MainActor`. Stateless between calls apart from its dependencies; the flow model holds the
/// source and the pending decision. It never touches `LinkParameterBroker`; it logs only `handshake.start`,
/// `handshake.outcome` and `add.result`.
@MainActor
public final class AddServerPipeline {
  private let store: any AddServerStore
  private let probe: any ServerProbe
  private let now: @Sendable () -> Date
  private let log = Logger.pulse(.onboarding)
  private let handshakeLog = Logger.pulse(.handshake)

  /// - Parameters:
  ///   - store: the app's `ConnectionStore`.
  ///   - probe: the handshake probe; in production `PulseServerProbe(store: store)`.
  ///   - now: wall-clock source for `HandshakeRecord.at`.
  public convenience init(store: ConnectionStore, probe: any ServerProbe,
                          now: @escaping @Sendable () -> Date = { Date() }) {
    self.init(store: store as any AddServerStore, probe: probe, now: now)
  }

  /// Test seam: any store conforming to `AddServerStore`.
  init(store: any AddServerStore, probe: any ServerProbe, now: @escaping @Sendable () -> Date) {
    self.store = store
    self.probe = probe
    self.now = now
  }

  /// Runs the pipeline for a confirmed source. Never throws; every outcome is an `AddResult`.
  /// - `.added(id)` / `.addedIncompatible(id, side)`: saved and active.
  /// - `.duplicate(id)`: the address is saved; nothing changed.
  /// - `.needsDecision(failure)`: the handshake failed; nothing saved. Follow with `saveAnyway` or drop.
  /// - `.cancelled`: the calling task was cancelled before the save; nothing saved.
  /// - `.refused(refusal)`: re-normalisation refused the address; nothing was sent.
  /// - `.saveFailed(error)`: `ConnectionStore.add` threw this `StoreError`; nothing changed.
  public func add(_ source: AddSource) async -> AddResult {
    let (result, address) = await performAdd(source)
    logResult(result, source: source, address: address)
    return result
  }

  /// Saves and activates after a `.needsDecision(failure)` result, recording `failure` as the handshake outcome.
  /// Returns `.added(id)`, `.duplicate(id)` if it was saved meanwhile, `.refused` or `.saveFailed(error)`.
  public func saveAnyway(_ source: AddSource, failure: AddFailure) async -> AddResult {
    let result: AddResult
    var address: URL?
    switch normalised(source) {
    case .failure(let refusal):
      result = .refused(refusal)
    case .success(let baseURL):
      address = baseURL
      let record = HandshakeRecord(outcome: .known(failure.recordOutcome), contract: nil, capabilities: [], at: now())
      result = await save(baseURL, record) { .added($0) }
    }
    logResult(result, source: source, address: address)
    return result
  }

  /// Switches to an already-saved server after the operator chose Switch. Returns `.duplicate(id)`.
  /// Calling it for the active server is a no-op that also returns `.duplicate(id)`.
  public func switchToExisting(_ id: ServerID) async -> AddResult {
    await store.switchTo(id)
    let result = AddResult.duplicate(id)
    log.notice("add.result source=switch result=duplicate server=\(id, privacy: .public)")
    return result
  }

  /// The saved server whose normalised address equals `baseURL`, if any. Used by the confirm sheet.
  public func match(for baseURL: URL) -> SavedServer? {
    store.servers.first { $0.baseURL.absoluteString == baseURL.absoluteString }
  }

  // MARK: Algorithm

  private func performAdd(_ source: AddSource) async -> (AddResult, URL?) {
    // 1. Normalise. Links and bases are already normalised; re-normalising is idempotent and turns a hand-built
    //    `.base(URL)` with an unsafe address into `.refused`.
    #if DEBUG
    if case .debugMock(let url) = source { return (await addDebugMock(url), url) }
    #endif
    let baseURL: URL
    switch normalised(source) {
    case .success(let url): baseURL = url
    case .failure(let refusal): return (.refused(refusal), nil)
    }

    // 2. Duplicate.
    if let existing = match(for: baseURL) { return (.duplicate(existing.id), baseURL) }

    // 3. Handshake, bounded by `Timing.sessionTimeout` inside `PulseClient`.
    let probed = await runProbe(baseURL)

    // 4. Last cancellation point before any store change.
    if Task.isCancelled { return (.cancelled, baseURL) }

    // 5. By outcome.
    switch probed {
    case .success(let session):
      let decision = Compatibility.decide(client: .current, session: session)
      let record = HandshakeRecord(
        outcome: .known(decision.recordOutcome),
        contract: session.contract.map { ContractVersion(major: $0.major, minor: $0.minor) },
        capabilities: session.contract?.capabilities ?? [],
        at: now())
      return (await save(baseURL, record, result: decision.addResult), baseURL)
    case .failure(.cancelled):
      return (.cancelled, baseURL)
    case .failure(.incompatible(let decision)):
      // Not raised by `PulseClient`; handled like a session with that decision and no contract version.
      let record = HandshakeRecord(outcome: .known(decision.recordOutcome), contract: nil, capabilities: [], at: now())
      return (await save(baseURL, record, result: decision.addResult), baseURL)
    case .failure(let error):
      return (.needsDecision(AddFailure(handshakeError: error)), baseURL)
    }
  }

  private func normalised(_ source: AddSource) -> Result<URL, BaseRefusal> {
    switch source {
    case .link(let link, _): AddressNormaliser.normaliseBase(link.baseURL.absoluteString)
    case .base(let url): AddressNormaliser.normaliseBase(url.absoluteString)
    #if DEBUG
    case .debugMock(let url): .success(url)
    #endif
    }
  }

  /// Runs the probe and logs `handshake.start` / `handshake.outcome` with `server=pending`.
  private func runProbe(_ baseURL: URL) async -> Result<SessionPayload, PulseError> {
    handshakeLog.info("handshake.start server=pending trigger=add")
    let started = ContinuousClock.now
    let probed: Result<SessionPayload, PulseError>
    do throws(PulseError) { probed = .success(try await probe.session(at: baseURL)) }
    catch { probed = .failure(error) }
    let elapsed = ContinuousClock.now - started
    let durationMs = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)

    let outcome: String
    var contract = "none"
    var capabilities = ""
    switch probed {
    case .success(let session):
      outcome = Compatibility.decide(client: .current, session: session).recordOutcome.rawValue
      if let c = session.contract {
        contract = "\(c.major).\(c.minor)"
        capabilities = c.capabilities.joined(separator: ",")
      }
    case .failure(.cancelled):
      outcome = "cancelled"
    case .failure(.incompatible(let decision)):
      outcome = decision.recordOutcome.rawValue
    case .failure(let error):
      outcome = AddFailure(handshakeError: error).recordOutcome.rawValue
    }
    handshakeLog.notice("""
      handshake.outcome server=pending outcome=\(outcome, privacy: .public) \
      contract=\(contract, privacy: .public) capabilities=\(capabilities, privacy: .public) \
      durationMs=\(durationMs, privacy: .public)
      """)
    return probed
  }

  /// Shared tail of `add` and `saveAnyway`.
  private func save(_ baseURL: URL, _ record: HandshakeRecord,
                    result: (ServerID) -> AddResult) async -> AddResult {
    do throws(StoreError) {
      switch try await store.add(baseURL: baseURL, nickname: nil, handshake: record, activate: true) {
      case .saved(let id): return result(id)
      case .alreadySaved(let id): return .duplicate(id)
      }
    } catch {
      return .saveFailed(error)
    }
  }

  #if DEBUG
  /// No confirmation, no normalisation, no decision UI: DebugSupport already accepted only loopback addresses.
  /// Dedupes by exact `baseURL`, and saves and activates even when the handshake fails.
  private func addDebugMock(_ url: URL) async -> AddResult {
    if let existing = match(for: url) {
      await store.switchTo(existing.id)            // the last one becomes active
      return .duplicate(existing.id)
    }
    let record: HandshakeRecord
    switch await runProbe(url) {
    case .success(let session):
      let decision = Compatibility.decide(client: .current, session: session)
      record = HandshakeRecord(outcome: .known(decision.recordOutcome),
                               contract: session.contract.map { ContractVersion(major: $0.major, minor: $0.minor) },
                               capabilities: session.contract?.capabilities ?? [], at: now())
    case .failure(.incompatible(let decision)):
      record = HandshakeRecord(outcome: .known(decision.recordOutcome), contract: nil, capabilities: [], at: now())
    case .failure(let error):
      record = HandshakeRecord(outcome: .known(AddFailure(handshakeError: error).recordOutcome),
                               contract: nil, capabilities: [], at: now())   // saved anyway
    }
    return await save(url, record) { .added($0) }
  }
  #endif

  // MARK: Logging

  private func logResult(_ result: AddResult, source: AddSource, address: URL?) {
    let sourceName: String
    var originName = "none"
    switch source {
    case .link(_, let origin):
      sourceName = "link"
      originName = origin.logName
    case .base:
      sourceName = "base"
      originName = AddOrigin.manualEntry.logName
    #if DEBUG
    case .debugMock:
      sourceName = "debugMock"
    #endif
    }
    let server = result.serverID.map(\.description) ?? "none"
    let failure = result.failureName
    let addressText = address?.absoluteString ?? "none"
    log.notice("""
      add.result source=\(sourceName, privacy: .public) origin=\(originName, privacy: .public) \
      result=\(result.caseName, privacy: .public) failure=\(failure, privacy: .public) \
      server=\(server, privacy: .public) address=\(addressText, privacy: .private)
      """)
  }
}

// MARK: - Mapping helpers

extension Compatibility {
  /// `compatible` → `.compatible`, `serverTooOld` → `.serverTooOld`, `clientTooOld` → `.clientTooOld`.
  var recordOutcome: HandshakeRecord.Outcome {
    switch self {
    case .compatible: .compatible
    case .serverTooOld: .serverTooOld
    case .clientTooOld: .clientTooOld
    }
  }

  /// The add result for a saved server under this decision.
  func addResult(_ id: ServerID) -> AddResult {
    if let side = sideToUpdate { .addedIncompatible(id, side) } else { .added(id) }
  }
}

extension AddFailure {
  /// Maps a failed add handshake. `.cancelled` and `.incompatible` never reach it (handled earlier); both map to
  /// `.unreachable` defensively.
  init(handshakeError error: PulseError) {
    switch error {
    case .unreachable, .timeout: self = .unreachable
    case .certificateUntrusted: self = .certificateNotTrusted
    case .nonPulse: self = .nonPulse
    case .notReady: self = .serverUnhealthy(.api(code: APIErrorCode.notReady.rawValue, message: ""))
    case .server(_, let code, let message, _, _): self = .serverUnhealthy(.api(code: code.rawValue, message: message))
    case .bundle(let kind, let message): self = .serverUnhealthy(.bundle(kind: kind.rawValue, message: message))
    case .decoding: self = .serverUnhealthy(.decoding)
    case .incompatible, .cancelled: self = .unreachable
    }
  }

  /// The persisted outcome for a saved-anyway server. A `NOT_READY` failure records `serverStarting`, so the saved
  /// server shows pending "Server starting", never unhealthy.
  var recordOutcome: HandshakeRecord.Outcome {
    switch self {
    case .unreachable: .unreachable
    case .certificateNotTrusted: .certificateNotTrusted
    case .nonPulse: .nonPulse
    case .serverUnhealthy(.api(let code, _)) where code == APIErrorCode.notReady.rawValue: .serverStarting
    case .serverUnhealthy: .serverUnhealthy
    }
  }

  /// A value-free case name for logs.
  var caseName: String {
    switch self {
    case .unreachable: "unreachable"
    case .certificateNotTrusted: "certificateNotTrusted"
    case .nonPulse: "nonPulse"
    case .serverUnhealthy(.api(let code, _)) where code == APIErrorCode.notReady.rawValue: "serverStarting"
    case .serverUnhealthy: "serverUnhealthy"
    }
  }
}

extension AddOrigin {
  /// The `origin` field of `add.result`.
  var logName: String {
    switch self {
    case .scan: "scan"
    case .manualEntry: "manualEntry"
    case .external: "external"
    }
  }
}

extension AddResult {
  /// A value-free case name for logs.
  var caseName: String {
    switch self {
    case .added: "added"
    case .addedIncompatible: "addedIncompatible"
    case .duplicate: "duplicate"
    case .needsDecision: "needsDecision"
    case .cancelled: "cancelled"
    case .refused: "refused"
    case .saveFailed: "saveFailed"
    }
  }

  /// The server the result names, if any.
  var serverID: ServerID? {
    switch self {
    case .added(let id), .addedIncompatible(let id, _), .duplicate(let id): id
    case .needsDecision, .cancelled, .refused, .saveFailed: nil
    }
  }

  /// The failure or refusal case name, or `none`.
  var failureName: String {
    switch self {
    case .needsDecision(let failure): failure.caseName
    case .refused(let refusal): refusal.rawValue
    case .added, .addedIncompatible, .duplicate, .cancelled, .saveFailed: "none"
    }
  }
}

extension AddServerPipeline {
  /// The active server's id, for the confirm sheet's "already active" status.
  var activeServerID: ServerID? { store.active?.id }
}
