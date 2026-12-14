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
  /// The bodies the three push routes serve.
  let push: PushFixtures

  /// Push fixtures, loaded and synthesized at start; never read from disk at request time.
  struct PushFixtures: Sendable {
    /// `push-pairing/redeemed`, 201.
    let redeemed: Body
    /// `push-device/registered`, 200. Re-parsed per request to echo the request's preferences and environment.
    let registered: Body
    /// `push-device/unauthorized`, 401. Served by the revoke switch and the Authorization checks.
    let unauthorized: Body
    /// The 400 `invalid-request` error per push operation (`deviceRemove` uses the PUT one).
    let invalidRequest: [MockOperation: Body]
    /// `errors/internal-error` with status 500.
    let internalError: Body
    /// The synthesized 405 `METHOD_NOT_ALLOWED` envelope.
    let methodNotAllowed: Body
    /// The typical session with the push-capability fixture's `contract` member, serialised with sorted keys.
    let pushCapableSession: Data
    /// The credential the `redeemed` fixture issues.
    let issuedCredential: String?
    /// The `deviceId` the `redeemed` fixture issues: the session `device.id` of a recognised device.
    let deviceID: String?
    /// `push-follow/invalid-request`, 400.
    let followInvalid: Body
    /// `push-follow/alert-not-found`, 404.
    let followNotFound: Body
    /// `push-follow/follow-limit`, 409.
    let followLimit: Body

    /// The synthesized 405 body. The contract fixes only the code and status; the message is never shown to users.
    static let methodNotAllowedBody = Data(
      #"{"code":"METHOD_NOT_ALLOWED","message":"Push notifications are not configured on this server."}"#.utf8)

    /// The stored body for a synthesized selection. `timeout` stores an empty 0-status marker (the router holds
    /// instead of serving it); `registered-unknown-environment` stores the registered fixture with the unknown
    /// environment, and its preferences are echoed per request.
    func synthesized(_ scenario: PushScenario, for operation: MockOperation) -> Body {
      switch scenario {
      case .pushNotConfigured: methodNotAllowed
      case .deviceRemoved: Body(status: 204, data: Data())
      case .timeout: Body(status: 0, data: Data())
      case .serverError: internalError
      case .registeredUnknownEnvironment:
        Body(status: registered.status, data: PushRouter.echo(
          request: Data(), over: registered.data, echoEnvironment: false,
          environment: PushScenario.unknownEnvironment))
      }
    }
  }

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
      catch { throw .indexUndecodable(reason: "a session object could not be re-serialised") }
    }

    var clientTooOld = try session(of: "client-too-old")
    guard var contract = clientTooOld["contract"] as? [String: Any] else {
      throw .indexUndecodable(reason: "handshake fixture 'client-too-old' has no session contract")
    }
    contract["major"] = ContractRequirement.current.major + 1
    clientTooOld["contract"] = contract

    func object(_ data: Data, _ name: String) throws(FixtureCatalogError) -> [String: Any] {
      guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
        throw .indexUndecodable(reason: "fixture '\(name)' is not a JSON object")
      }
      return object
    }
    let typicalSession = try body(.session, .response, "typical")
    var pushSession = try object(typicalSession.data, "session/typical")
    let capable = try object(try body(.session, .response, "push-capability").data, "session/push-capability")
    guard let pushContract = capable["contract"] as? [String: Any] else {
      throw .indexUndecodable(reason: "session fixture 'push-capability' has no contract")
    }
    pushSession["contract"] = pushContract
    let redeemed = try body(.pairingRedeem, .response, "redeemed")
    let internalError = try body(.anyAPI, .error, "internal-error")
    let putInvalid = try body(.deviceRegister, .error, "invalid-request")
    let redeemedObject = try object(redeemed.data, "push-pairing/redeemed")
    let push = PushFixtures(
      redeemed: redeemed,
      registered: try body(.deviceRegister, .response, "registered"),
      unauthorized: try body(.deviceRegister, .error, "unauthorized"),
      invalidRequest: [
        .pairingRedeem: try body(.pairingRedeem, .error, "invalid-request"),
        .deviceRegister: putInvalid,
        .deviceRemove: putInvalid,
      ],
      internalError: Body(status: 500, data: internalError.data),
      methodNotAllowed: Body(status: 405, data: PushFixtures.methodNotAllowedBody),
      pushCapableSession: try serialise(pushSession),
      issuedCredential: redeemedObject["credential"] as? String,
      deviceID: redeemedObject["deviceId"] as? String,
      followInvalid: try body(.follow, .error, "invalid-request"),
      followNotFound: try body(.follow, .error, "alert-not-found"),
      followLimit: try body(.follow, .error, "follow-limit")
    )

    return MockFixtureSet(
      typical: try table(readOperations, .response, "typical"),
      notReady: try table([.alerts, .estate, .timeline], .error, "error-not-ready"),
      bundleError: try table(viewOperations + historyOperations, .error, "bundle-error"),
      invalidRequest: try table(readOperations, .error, "error-invalid-request"),
      queryNotFound: try table([.estateHistory, .targetHistory], .error, "error-query-not-found"),
      apiNotFound: try body(.anyAPI, .error, "api-not-found"),
      serverTooOldSession: try serialise(try session(of: "server-too-old-absent")),
      clientTooOldSession: try serialise(clientTooOld),
      transcript: try catalog.data(for: try entry(ContractOperation.events.rawValue, .stream, transcriptScenario)),
      push: push
    )
  }
}
