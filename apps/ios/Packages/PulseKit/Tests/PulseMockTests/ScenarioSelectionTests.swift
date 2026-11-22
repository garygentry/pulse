import Foundation
import PulseKit
import Testing
@testable import PulseMock

/// `MockServer.select(scenario:for:)`, `Configuration.scenarios` and their reply resolution.
@Suite("Mock scenario selection", .tags(.fixtures, .loopback), .timeLimit(.minutes(2)))
struct ScenarioSelectionTests {
  typealias S = MockTestSupport

  /// The eight selectable operations.
  static let operations: [ContractOperation] = [
    .overview, .alerts, .estate, .timeline, .estateHistory, .targetHistory, .alertHistory, .checkHistory,
  ]

  /// Every `response`/`error` entry of the eight operations.
  nonisolated static let selectable: [FixtureEntry] = {
    let entries = (try? FixtureCatalog.entries()) ?? []
    return entries.filter { entry in
      operations.contains { $0.rawValue == entry.operation }
        && (entry.kind == .known(.response) || entry.kind == .known(.error))
    }
  }()

  /// The general (unscoped) `MockOperation` for a contract operation.
  static func mockOperation(_ operation: ContractOperation) -> MockOperation? {
    switch operation {
    case .overview: .overview
    case .alerts: .alerts
    case .estate: .estate
    case .timeline: .timeline
    case .estateHistory: .historyEstate(query: nil)
    case .targetHistory: .historyTarget(query: nil)
    case .alertHistory: .historyAlerts
    case .checkHistory: .historyChecks
    default: nil
    }
  }

  /// A request target matching `operation`.
  static func path(_ operation: ContractOperation) -> String? {
    switch operation {
    case .overview: "/api/overview"
    case .alerts: "/api/alerts"
    case .estate: "/api/estate"
    case .timeline: "/api/timeline"
    case .estateHistory: "/api/history/estate/estate.liveness"
    case .targetHistory: "/api/history/target/host:web01/host.cpu.utilization"
    case .alertHistory: "/api/history/alerts?range=24h"
    case .checkHistory: "/api/history/checks/web"
    default: nil
    }
  }

  static let historyOperations: [ContractOperation] = [.estateHistory, .targetHistory, .alertHistory, .checkHistory]

  @Test("The guard: the index lists selectable entries for all eight operations")
  func selectableIsComplete() {
    #expect(Self.selectable.count > 100)
    for operation in Self.operations {
      #expect(Self.selectable.contains { $0.operation == operation.rawValue }, "\(operation.rawValue)")
    }
  }

  @Test("Every indexed response/error scenario is served with its status and exact bytes", arguments: selectable)
  func selectsEveryIndexedScenario(_ entry: FixtureEntry) async throws {
    let contract = try #require(entry.contractOperation)
    let operation = try #require(Self.mockOperation(contract))
    let target = try #require(Self.path(contract))
    let server = try await MockServer.start(configuration: S.quiet)
    try await server.select(scenario: entry.scenario, for: operation)
    let response = try await S.get(server, target)
    #expect(response.status == (entry.status ?? 200))
    #expect(response.body == (try server.catalog.data(for: entry)))
    await server.stop()
  }

  @Test("error-history-overloaded carries Retry-After: 1; no other error scenario does")
  func overloadedCarriesRetryAfter() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    for contract in Self.historyOperations {
      let operation = try #require(Self.mockOperation(contract))
      try await server.select(scenario: "error-history-overloaded", for: operation)
      let response = try await S.get(server, try #require(Self.path(contract)))
      #expect(response.status == 503, "\(contract.rawValue)")
      #expect(response.header("Retry-After") == "1", "\(contract.rawValue)")
      #expect(response.header("Cache-Control") == "no-store", "\(contract.rawValue)")
      try await server.select(scenario: "typical", for: operation)
    }
    await server.stop()

    // Every other error scenario, through the pure router.
    let catalog = try S.catalog()
    let others = Self.selectable.filter {
      $0.kind == .known(.error) && $0.scenario != "error-history-overloaded"
    }
    #expect(!others.isEmpty)
    for entry in others {
      let contract = try #require(entry.contractOperation)
      let operation = try #require(Self.mockOperation(contract))
      let selected = ServerState.SelectedBody(
        scenario: entry.scenario,
        body: MockFixtureSet.Body(status: entry.status ?? 200, data: try catalog.data(for: entry)))
      let response = try respond(
        try #require(Self.path(contract)), selection: MockSelection(selections: [operation: selected]))
      #expect(response.header("Retry-After") == nil, "\(entry.description)")
    }
  }

  @Test("A scoped target query fails only that query, for any drilldown id")
  func scopedTargetQuery() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    try await server.select(scenario: "error-source-timeout", for: .historyTarget(query: "host.cpu.utilization"))
    let errorBody = try S.fixture(.targetHistory, .error, "error-source-timeout")
    let typical = try S.fixture(.targetHistory, .response, "typical")
    for drilldown in ["host:web01", "svc:web01%2Fapi"] {
      let failing = try await S.get(server, "/api/history/target/\(drilldown)/host.cpu.utilization")
      #expect(failing.status != 200, "\(drilldown)")
      #expect(failing.body == errorBody, "\(drilldown)")
      let other = try await S.get(server, "/api/history/target/\(drilldown)/host.memory.utilization")
      #expect(other.status == 200, "\(drilldown)")
      #expect(other.body == typical, "\(drilldown)")
    }
    await server.stop()
  }

  @Test("A specific query selection beats the general one")
  func specificBeatsGeneral() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    try await server.select(scenario: "empty", for: .historyTarget(query: nil))
    try await server.select(scenario: "error-target-not-found", for: .historyTarget(query: "host.cpu.utilization"))
    let specific = try await S.get(server, "/api/history/target/host:web01/host.cpu.utilization")
    #expect(specific.status == 404)
    #expect(specific.body == (try S.fixture(.targetHistory, .error, "error-target-not-found")))
    let general = try await S.get(server, "/api/history/target/host:web01/host.load.1m")
    #expect(general.status == 200)
    #expect(general.body == (try S.fixture(.targetHistory, .response, "empty")))
    await server.stop()
  }

  @Test("Selecting typical serves the preloaded body and removes the key")
  func typicalRestores() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    try await server.select(scenario: "empty", for: .alerts)
    #expect(try await S.get(server, "/api/alerts").body == (try S.fixture(.alerts, .response, "empty")))
    try await server.select(scenario: "typical", for: .alerts)
    #expect(try await S.get(server, "/api/alerts").body == server.fixtures.typical[.alerts]?.data)
    let remaining = server.state.withLock { $0.selections.isEmpty && $0.overrides.isEmpty }
    #expect(remaining)
    await server.stop()
  }

  @Test("A view selection publishes one tick changing only that view's identity, and its ETag")
  func viewSelectionBumpsIdentity() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    let before = server.currentTick
    let oldTag = try #require(try await S.get(server, "/api/alerts").header("ETag"))
    try await server.select(scenario: "empty", for: .alerts)
    let after = server.currentTick
    #expect(after.seq == before.seq + 1)
    let changed = Set(after.identities.keys.filter { after.identities[$0] != before.identities[$0] })
    #expect(changed == ["alerts"])
    let fresh = try await S.get(server, "/api/alerts", headers: ["If-None-Match: \(oldTag)"])
    #expect(fresh.status == 200)
    let newTag = try #require(fresh.header("ETag"))
    #expect(newTag != oldTag)
    #expect(try await S.get(server, "/api/alerts", headers: ["If-None-Match: \(newTag)"]).status == 304)
    await server.stop()
  }

  @Test("A history selection emits no tick")
  func historySelectionNoTick() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    let before = server.currentTick.seq
    try await server.select(scenario: "empty", for: .historyAlerts)
    try await server.select(scenario: "error-source-timeout", for: .historyTarget(query: "host.cpu.utilization"))
    try await server.select(scenario: "empty", for: .historyEstate(query: nil))
    try await server.select(scenario: "empty", for: .historyChecks)
    #expect(server.currentTick.seq == before)
    await server.stop()
  }

  @Test("Conditions keep precedence over a selection")
  func conditionWins() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    try await server.apply(.unhealthy)
    try await server.select(scenario: "max-size", for: .overview)
    let unhealthy = try await S.get(server, "/api/overview")
    #expect(unhealthy.body == (try S.fixture(.overview, .error, "bundle-error")))
    try await server.apply(.normal)
    let normal = try await S.get(server, "/api/overview")
    #expect(normal.status == 200)
    #expect(normal.body == (try S.fixture(.overview, .response, "max-size")))
    await server.stop()
  }

  @Test("An unknown scenario or query id throws .unknownScenario")
  func unknownScenarioThrows() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    await #expect(throws: MockServerError.unknownScenario(operation: "alerts", scenario: "nope")) {
      try await server.select(scenario: "nope", for: .alerts)
    }
    await #expect(throws: MockServerError.unknownScenario(
      operation: "history-target:no.such.query", scenario: "typical")) {
      try await server.select(scenario: "typical", for: .historyTarget(query: "no.such.query"))
    }
    await #expect(throws: MockServerError.unknownScenario(
      operation: "history-estate:no.such.query", scenario: "empty")) {
      try await server.select(scenario: "empty", for: .historyEstate(query: "no.such.query"))
    }
    // Stream and handshake scenarios are not response/error fixtures.
    await #expect(throws: MockServerError.unknownScenario(operation: "alerts", scenario: "stream-typical")) {
      try await server.select(scenario: "stream-typical", for: .alerts)
    }
    await #expect(throws: MockServerError.unknownScenario(operation: "overview", scenario: "client-too-old")) {
      try await server.select(scenario: "client-too-old", for: .overview)
    }
    await server.stop()
  }

  @Test("After stop() both methods throw .stopped")
  func stoppedThrows() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    await server.stop()
    await #expect(throws: MockServerError.stopped) { try await server.select(scenario: "empty", for: .alerts) }
    await #expect(throws: MockServerError.stopped) { try await server.overrideBody(Data(), for: .alerts) }
  }

  @Test("Configuration.scenarios apply from the first request; an unknown one fails start before binding")
  func startAppliesConfiguredScenarios() async throws {
    var configuration = S.quiet
    configuration.scenarios = [.alerts: "empty"]
    let server = try await MockServer.start(configuration: configuration)
    #expect(server.currentTick.seq == server.playback.initialTick.seq)
    #expect(try await S.get(server, "/api/alerts").body == (try S.fixture(.alerts, .response, "empty")))

    // A held port proves the scenarios are checked first: binding it would throw bindFailed.
    configuration.scenarios = [.alerts: "nope"]
    await #expect(throws: MockServerError.unknownScenario(operation: "alerts", scenario: "nope")) {
      _ = try await MockServer.start(port: server.port, configuration: configuration)
    }
    await server.stop()
  }

  @Test("Concurrent selects and GETs never see torn state")
  func concurrentSelectsAreSafe() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    let empty = try S.fixture(.alerts, .response, "empty")
    let maxSize = try S.fixture(.alerts, .response, "max-size")
    var selects: [Task<Void, any Error>] = []
    for i in 0..<50 {
      selects.append(Task { try await server.select(scenario: i.isMultiple(of: 2) ? "empty" : "max-size", for: .alerts) })
    }
    var gets: [Task<Data, any Error>] = []
    for _ in 0..<10 {
      gets.append(Task { try await S.get(server, "/api/alerts").body })
    }
    for task in selects { try await task.value }
    for task in gets {
      let body = try await task.value
      #expect(body == empty || body == maxSize || body == server.fixtures.typical[.alerts]?.data)
    }
    let final = try await S.get(server, "/api/alerts").body
    #expect(final == empty || final == maxSize)
    await server.stop()
  }

  /// The router's reply under `selection` as a plain response.
  func respond(_ target: String, selection: MockSelection) throws -> HTTPResponse {
    let request = try S.request(target)
    let reply = MockRouter.reply(
      to: request, route: MockRouter.match(request), condition: .normal, fixtures: try S.fixtures(),
      playback: try S.playback(), ticks: try S.initialTicks(), selection: selection)
    guard case .response(let response) = reply else { throw RawHTTPError(description: "\(target) opened a stream") }
    return response
  }
}
