import ConnectionStore
import PulseKit

/// Hands claimed connect-link parameters to the feature that claimed them, in memory only.
///
/// Concurrency domain: `@MainActor`. One instance per app (owned by `OnboardingCoordinator`).
/// It never touches the Keychain, attachments, defaults, files or any logger.
///
/// Lifecycle of one link's values: `hold` when the link is received (only retained names are kept, the rest are
/// dropped), then either `discard` (cancel, decline, abandonment) or `handOff` after the operator confirmed and the
/// server was saved or matched. A handed-off value whose claimant has not registered yet waits `Timing.claimHold`.
@MainActor
public final class LinkParameterBroker {
  /// A claimant's handler: the server the link was confirmed for, and the value. Runs synchronously on the main
  /// actor at handoff; a claimant that needs async work starts its own task.
  public typealias Handler = @MainActor (ServerID, SecretParameter) -> Void

  /// Identifies one link's held values.
  struct HoldID: Hashable, Sendable { let raw: UInt64 }

  /// A handed-off value whose claimant has not registered yet.
  private struct Awaiting {
    let server: ServerID
    let value: SecretParameter
    let generation: UInt64
    let expiry: Task<Void, Never>
  }

  /// Names retained even before any claimant registers, so `Timing.claimHold` can cover a late registration.
  /// Mirrors `KNOWN_LINK_PARAMS` in `packages/web-data/src/contract/connect-link.ts`.
  public static let knownParameterNames: Set<String> = ["pair"]

  /// Names the contract reserves for the link itself.
  static let reservedParameterNames: Set<String> = ["v", "url"]

  private var handlers: [String: Handler] = [:]
  private var held: [HoldID: [String: SecretParameter]] = [:]
  private var awaiting: [String: Awaiting] = [:]
  private var nextID: UInt64 = 0
  private let clock: any Clock<Duration>
  private let onProgrammerError: @MainActor (String) -> Void

  /// - Parameter clock: drives the `Timing.claimHold` expiry. Tests inject a test clock.
  public convenience init(clock: any Clock<Duration> = ContinuousClock()) {
    self.init(clock: clock, onProgrammerError: reportBrokerMisuse)
  }

  /// Test seam: `onProgrammerError` receives a value-free description of a misused `claim`.
  init(clock: any Clock<Duration>, onProgrammerError: @escaping @MainActor (String) -> Void) {
    self.clock = clock
    self.onProgrammerError = onProgrammerError
  }

  /// Registers `handler` for parameter `name`. Call at app start.
  ///
  /// - `name` must match `^[a-z][a-z0-9-]{0,31}$` and must not be `v` or `url`; otherwise it is a programmer error
  ///   (`assertionFailure` in Debug; in Release a `.fault` log and the claim is ignored).
  /// - A second claim for the same name is a programmer error (`assertionFailure` in Debug; in Release a `.fault`
  ///   log and the first claim wins).
  /// - If a value for `name` is already waiting for a claimant, it is delivered to `handler` immediately.
  public func claim(_ name: String, handler: @escaping Handler) {
    guard Self.isValidName(name) else {
      onProgrammerError("name=\(name) reason=invalidName")
      return
    }
    guard Self.reservedParameterNames.contains(name) == false else {
      onProgrammerError("name=\(name) reason=reservedName")
      return
    }
    guard handlers[name] == nil else {
      onProgrammerError("name=\(name) reason=duplicateClaim")
      return
    }
    handlers[name] = handler
    if let waiting = awaiting.removeValue(forKey: name) {
      waiting.expiry.cancel()
      handler(waiting.server, waiting.value)
    }
  }

  // MARK: Flow-model API

  /// The names `hold` keeps: every registered claim plus `knownParameterNames`.
  var retainedNames: Set<String> { Set(handlers.keys).union(Self.knownParameterNames) }

  /// Wraps the retained extras of a just-received link. Every other extra is dropped here and never read again.
  /// Returns `nil` when nothing is retained. No timer runs while held.
  func hold(_ extras: [String: String]) -> HoldID? {
    let retained = retainedNames
    let values = extras.filter { retained.contains($0.key) }.mapValues(SecretParameter.init)
    guard values.isEmpty == false else { return nil }
    nextID &+= 1
    let id = HoldID(raw: nextID)
    held[id] = values
    return id
  }

  /// Drops everything held for `id` at once. Unknown or `nil` ids are a no-op.
  func discard(_ id: HoldID?) {
    guard let id else { return }
    held[id] = nil
  }

  /// Delivers everything held for `id` to its claimants with `server`, or parks it for `Timing.claimHold`.
  /// Returns how many values it delivered or parked.
  @discardableResult
  func handOff(_ id: HoldID?, to server: ServerID) -> Int {
    guard let id, let values = held.removeValue(forKey: id) else { return 0 }
    for (name, value) in values {
      if let handler = handlers[name] {
        handler(server, value)
      } else {
        park(name, server: server, value: value)
      }
    }
    return values.count
  }

  #if DEBUG
  // MARK: Debug entry point

  /// Debug only: delivers `value` for the `pair` claim with `server`, exactly as a confirmed connect link would, or
  /// parks it for `Timing.claimHold` when nothing has claimed `pair` yet. The Debug pair link uses it to reach the
  /// pairing flow for an already-saved server without changing link validation.
  public func debugHandOffPair(_ value: String, to server: ServerID) {
    let parameter = SecretParameter(value)
    if let handler = handlers[Self.pairParameterName] {
      handler(server, parameter)
    } else {
      park(Self.pairParameterName, server: server, value: parameter)
    }
  }

  /// The parameter name the Debug entry point delivers.
  static let pairParameterName = "pair"
  #endif

  // MARK: Test observation

  /// Number of live holds.
  var heldCount: Int { held.count }
  /// Names of the values held for `id`.
  func heldNames(_ id: HoldID?) -> Set<String> {
    guard let id, let values = held[id] else { return [] }
    return Set(values.keys)
  }
  /// Names handed off and waiting for a claimant.
  var awaitingNames: Set<String> { Set(awaiting.keys) }

  // MARK: Private

  private func park(_ name: String, server: ServerID, value: SecretParameter) {
    awaiting[name]?.expiry.cancel()                // the latest link wins for a name
    nextID &+= 1
    let generation = nextID
    let clock = self.clock
    let expiry = Task { [weak self] in
      do { try await clock.sleep(for: Timing.claimHold) } catch { return }   // cancelled: delivered or replaced
      self?.expire(name, generation: generation)
    }
    awaiting[name] = Awaiting(server: server, value: value, generation: generation, expiry: expiry)
  }

  private func expire(_ name: String, generation: UInt64) {
    guard awaiting[name]?.generation == generation else { return }
    awaiting[name] = nil                           // dropped unread
  }

  /// `^[a-z][a-z0-9-]{0,31}$`, checked by hand.
  static func isValidName(_ name: String) -> Bool {
    let scalars = Array(name.unicodeScalars)
    guard let first = scalars.first, scalars.count <= 32, ("a"..."z").contains(first) else { return false }
    return scalars.dropFirst().allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" }
  }
}
