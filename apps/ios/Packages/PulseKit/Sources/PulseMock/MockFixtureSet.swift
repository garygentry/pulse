import Foundation
import PulseKit

/// Every body the mock serves, loaded once at start, before the listener binds.
///
/// Bodies are chosen through `contract/index.json` by `(operation, kind, scenario)`; no file name is hard-coded. A
/// missing entry or file fails `MockServer.start`, never a request. `status` comes from the index entry.
struct MockFixtureSet: Sendable {
  struct Body: Sendable, Hashable {
    let status: Int
    let data: Data
  }

  /// The nine HTTP read operations.
  static let readOperations: [ContractOperation] = [
    .session, .overview, .alerts, .estate, .timeline,
    .estateHistory, .targetHistory, .alertHistory, .checkHistory,
  ]
  static let viewOperations: [ContractOperation] = [.overview, .alerts, .estate, .timeline]
  static let historyOperations: [ContractOperation] = [.estateHistory, .targetHistory, .alertHistory, .checkHistory]

  let typical: [ContractOperation: Body]
  /// Alerts, estate, timeline (overview's is not served: under `.notReady` overview answers 200 without an ETag).
  let notReady: [ContractOperation: Body]
  /// The four views and the four history operations.
  let bundleError: [ContractOperation: Body]
  /// Every HTTP read operation.
  let invalidRequest: [ContractOperation: Body]
  /// Estate and target history.
  let queryNotFound: [ContractOperation: Body]
  let apiNotFound: Body
  /// The `session` member of the handshake fixture with no `contract` member.
  let serverTooOldSession: Data
  /// The `session` member of the client-too-old handshake fixture with `contract.major` raised past the app's.
  let clientTooOldSession: Data
  let transcript: Data

  static func load(from catalog: FixtureCatalog, transcriptScenario: String) throws(FixtureCatalogError)
    -> MockFixtureSet
  {
    let entries = try catalog.entries()

    func entry(_ operation: String, _ kind: FixtureKind, _ scenario: String) throws(FixtureCatalogError)
      -> FixtureEntry
    {
      let matches = entries.filter {
        $0.operation == operation && $0.kind == .known(kind) && $0.scenario == scenario
      }
      guard let first = matches.first else {
        throw .noEntry(operation: operation, kind: kind.rawValue, scenario: scenario)
      }
      guard matches.count == 1 else {
        throw .ambiguousEntry(operation: operation, kind: kind.rawValue, scenario: scenario)
      }
      return first
    }
    func body(_ operation: ContractOperation, _ kind: FixtureKind, _ scenario: String) throws(FixtureCatalogError)
      -> Body
    {
      let found = try entry(operation.rawValue, kind, scenario)
      return Body(status: found.status ?? 200, data: try catalog.data(for: found))
    }
    func table(_ operations: [ContractOperation], _ kind: FixtureKind, _ scenario: String)
      throws(FixtureCatalogError) -> [ContractOperation: Body]
    {
      var result: [ContractOperation: Body] = [:]
      for operation in operations { result[operation] = try body(operation, kind, scenario) }
      return result
    }
    func session(of scenario: String) throws(FixtureCatalogError) -> [String: Any] {
      let data = try catalog.data(for: try entry(ContractOperation.handshake.rawValue, .handshake, scenario))
      guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            let session = object["session"] as? [String: Any]
      else { throw .indexUndecodable(reason: "handshake fixture '\(scenario)' has no session object") }
      return session
    }
    func serialise(_ object: [String: Any]) throws(FixtureCatalogError) -> Data {
      do { return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) }
      catch { throw .indexUndecodable(reason: "a handshake session could not be re-serialised") }
    }

    var clientTooOld = try session(of: "client-too-old")
    guard var contract = clientTooOld["contract"] as? [String: Any] else {
      throw .indexUndecodable(reason: "handshake fixture 'client-too-old' has no session contract")
    }
    contract["major"] = ContractRequirement.current.major + 1
    clientTooOld["contract"] = contract

    return MockFixtureSet(
      typical: try table(readOperations, .response, "typical"),
      notReady: try table([.alerts, .estate, .timeline], .error, "error-not-ready"),
      bundleError: try table(viewOperations + historyOperations, .error, "bundle-error"),
      invalidRequest: try table(readOperations, .error, "error-invalid-request"),
      queryNotFound: try table([.estateHistory, .targetHistory], .error, "error-query-not-found"),
      apiNotFound: try body(.anyAPI, .error, "api-not-found"),
      serverTooOldSession: try serialise(try session(of: "server-too-old-absent")),
      clientTooOldSession: try serialise(clientTooOld),
      transcript: try catalog.data(for: try entry(ContractOperation.events.rawValue, .stream, transcriptScenario))
    )
  }
}
