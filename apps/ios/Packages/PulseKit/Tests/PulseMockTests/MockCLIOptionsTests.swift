import Foundation
import PulseKit
import Testing
@testable import PulseMock

/// `pulse-mock` option and interactive-command parsing.
@Suite("pulse-mock command line", .timeLimit(.minutes(1)))
struct MockCLIOptionsTests {
  @Test("No arguments gives the documented defaults")
  func defaults() throws {
    let options = try MockCLIOptions.parse([])
    #expect(options == MockCLIOptions())
    #expect(options.port == 8787)
    #expect(options.condition == .normal)
    #expect(options.contractDirectory == nil)
    #expect(options.heartbeat == .seconds(5))
    #expect(options.interactive)
    #expect(!options.control)
    #expect(options.configuration == MockServer.Configuration())
  }

  @Test("Every flag is parsed")
  func everyFlag() throws {
    let options = try MockCLIOptions.parse([
      "--port", "8799", "--condition", "incompatible.clientTooOld", "--contract-dir", "/tmp/contract",
      "--heartbeat", "2", "--no-interactive", "--control",
    ])
    #expect(options.port == 8799)
    #expect(options.condition == .incompatible(.clientTooOld))
    #expect(options.contractDirectory == URL(fileURLWithPath: "/tmp/contract", isDirectory: true))
    #expect(options.heartbeat == .seconds(2))
    #expect(!options.interactive)
    #expect(options.control)
    #expect(options.configuration.heartbeatInterval == .seconds(2))
    #expect(options.configuration.controlRoutes)
  }

  @Test("Port bounds: 0 and 65535 accepted")
  func portBounds() throws {
    #expect(try MockCLIOptions.parse(["--port", "0"]).port == 0)
    #expect(try MockCLIOptions.parse(["--port", "65535"]).port == 65535)
  }

  @Test("Heartbeat bounds: 1 and 60 accepted, fractions rounded to milliseconds")
  func heartbeatBounds() throws {
    #expect(try MockCLIOptions.parse(["--heartbeat", "1"]).heartbeat == .seconds(1))
    #expect(try MockCLIOptions.parse(["--heartbeat", "60"]).heartbeat == .seconds(60))
    #expect(try MockCLIOptions.parse(["--heartbeat", "1.5"]).heartbeat == .milliseconds(1_500))
  }

  @Test("A later flag overrides an earlier one")
  func lastWins() throws {
    #expect(try MockCLIOptions.parse(["--port", "1", "--port", "2"]).port == 2)
  }

  @Test("Errors", arguments: [
    (["--port", "70000"], MockCLIError.invalidPort("70000")),
    (["--port", "-1"], .invalidPort("-1")),
    (["--port", "eighty"], .invalidPort("eighty")),
    (["--condition", "bogus"], .unknownCondition("bogus")),
    (["--condition", "NotReady"], .unknownCondition("NotReady")),
    (["--heartbeat", "0"], .invalidHeartbeat("0")),
    (["--heartbeat", "61"], .invalidHeartbeat("61")),
    (["--heartbeat", "nan"], .invalidHeartbeat("nan")),
    (["--verbose"], .unknownFlag("--verbose")),
    (["8787"], .unknownFlag("8787")),
    (["--port"], .missingValue(flag: "--port")),
    (["--condition"], .missingValue(flag: "--condition")),
    (["--contract-dir"], .missingValue(flag: "--contract-dir")),
    (["--heartbeat"], .missingValue(flag: "--heartbeat")),
    (["--port", "--no-interactive"], .missingValue(flag: "--port")),
  ])
  func errors(arguments: [String], expected: MockCLIError) {
    #expect(throws: expected) { try MockCLIOptions.parse(arguments) }
  }

  @Test("--help and -h request help wherever they appear")
  func help() {
    #expect(throws: MockCLIError.helpRequested) { try MockCLIOptions.parse(["--help"]) }
    #expect(throws: MockCLIError.helpRequested) { try MockCLIOptions.parse(["--port", "1", "-h"]) }
    #expect(throws: MockCLIError.helpRequested) { try MockCLIOptions.parse(["--bogus", "--help"]) }
  }

  @Test("Usage lists every flag and every condition name")
  func usage() {
    let flags = [
      "--port", "--condition", "--contract-dir", "--heartbeat", "--no-interactive", "--control", "--help",
      "--scenario", "--push-capability", "--revoked", "--writes", "--write-latency",
    ]
    for flag in flags { #expect(MockCLIOptions.usage.contains(flag), "\(flag)") }
    for operation in Self.writeOperationNames { #expect(MockCLIOptions.usage.contains(operation), "\(operation)") }
    for command in ["writes", "latency", "follows"] {
      #expect(MockCLIOptions.interactiveHelp.contains(command), "\(command)")
      #expect(MockCLIOptions.usage.contains(command), "\(command)")
    }
    for condition in MockCondition.allNamed {
      #expect(MockCLIOptions.usage.contains(condition.name), "\(condition.name)")
    }
  }

  @Test("Every named condition round-trips through init(name:) and --condition")
  func conditionNamesRoundTrip() throws {
    for condition in MockCondition.allNamed {
      #expect(MockCondition(name: condition.name) == condition)
      #expect(try MockCLIOptions.parse(["--condition", condition.name]).condition == condition)
    }
  }

  @Test("unknownCondition's message lists every condition name")
  func unknownConditionMessage() {
    let message = MockCLIError.unknownCondition("x").description
    for condition in MockCondition.allNamed { #expect(message.contains(condition.name)) }
  }

  // MARK: --scenario

  @Test("--scenario repeats; the last value for an operation wins")
  func scenarioLastWins() throws {
    let options = try MockCLIOptions.parse(["--scenario", "alerts=empty", "--scenario", "alerts=max-size"])
    #expect(options.scenarios == [.alerts: "max-size"])
  }

  @Test("--scenario parses scoped history operations and passes through to configuration")
  func scenarioScoped() throws {
    let options = try MockCLIOptions.parse([
      "--scenario", "history-target:host.cpu.utilization=error-history-overloaded",
      "--scenario", "overview=empty", "--scenario", "history-estate=empty",
    ])
    let expected: [MockOperation: String] = [
      .historyTarget(query: "host.cpu.utilization"): "error-history-overloaded",
      .overview: "empty",
      .historyEstate(query: nil): "empty",
    ]
    #expect(options.scenarios == expected)
    #expect(options.configuration.scenarios == expected)
    #expect(MockCLIOptions().configuration.scenarios.isEmpty)
  }

  @Test("--scenario errors", arguments: [
    (["--scenario", "alerts"], MockCLIError.invalidScenario("alerts")),
    (["--scenario", "=x"], .invalidScenario("=x")),
    (["--scenario", "alerts="], .invalidScenario("alerts=")),
    (["--scenario", "bogus=x"], .unknownOperation("bogus")),
    (["--scenario", "alerts:q=x"], .unknownOperation("alerts:q")),
    (["--scenario"], .missingValue(flag: "--scenario")),
  ])
  func scenarioErrors(arguments: [String], expected: MockCLIError) {
    #expect(throws: expected) { try MockCLIOptions.parse(arguments) }
  }

  @Test("--scenario error messages and usage")
  func scenarioMessages() {
    #expect(MockCLIError.invalidScenario("alerts").description
      == "invalid scenario 'alerts': expected <operation>=<scenario>, e.g. "
      + "history-target:host.cpu.utilization=error-history-overloaded")
    #expect(MockCLIError.unknownOperation("bogus").description
      == "unknown operation 'bogus'; expected one of: overview, alerts, estate, timeline, "
      + "history-estate[:<queryId>], history-target[:<queryId>], history-alerts, history-checks, "
      + "pairing-redeem, device-register, device-remove, mutation-ack, mutation-ack-remove, mutation-silence, "
      + "mutation-silence-expire, follow, unfollow")
    #expect(MockCLIOptions.usage.contains("--scenario"))
  }

  /// The write and follow operation names `--scenario` accepts.
  static let writeOperationNames = [
    "mutation-ack", "mutation-ack-remove", "mutation-silence", "mutation-silence-expire", "follow", "unfollow",
  ]

  @Test("--scenario accepts every write and follow operation")
  func scenarioWriteOperations() throws {
    let options = try MockCLIOptions.parse(Self.writeOperationNames.flatMap { ["--scenario", "\($0)=succeeded"] })
    let expected: [MockOperation: String] = [
      .acknowledge: "succeeded", .removeAcknowledgement: "succeeded", .createSilence: "succeeded",
      .expireSilence: "succeeded", .follow: "succeeded", .unfollow: "succeeded",
    ]
    #expect(options.scenarios == expected)
    #expect(options.configuration.scenarios == expected)
    let message = MockCLIError.unknownOperation("x").description
    for name in Self.writeOperationNames { #expect(message.contains(name), "\(name)") }
  }

  // MARK: --writes and --write-latency

  @Test("--writes parses every form", arguments: [
    ("unsupported", MockWriteMode.unsupported),
    ("available", .available),
    ("denied:capability-false", .denied(.refused(.capabilityFalse))),
    ("denied:write-path-degraded", .denied(.refused(.writePathDegraded))),
    ("denied:proxy", .denied(.proxy)),
    ("denied:header-dropped", .denied(.headerDropped)),
  ])
  func writesFlag(raw: String, expected: MockWriteMode) throws {
    let options = try MockCLIOptions.parse(["--writes", raw])
    #expect(options.writes == expected)
    #expect(options.configuration.writes == expected)
    #expect(expected.description == raw)
  }

  @Test("--write-latency bounds: 0 and 60000 accepted")
  func writeLatencyBounds() throws {
    #expect(MockCLIOptions().writeLatency == .zero)
    #expect(try MockCLIOptions.parse(["--write-latency", "0"]).writeLatency == .zero)
    let options = try MockCLIOptions.parse(["--write-latency", "60000"])
    #expect(options.writeLatency == .milliseconds(60_000))
    #expect(options.configuration.writeLatency == .milliseconds(60_000))
    #expect(try MockCLIOptions.parse(["--write-latency", "250"]).configuration.writeLatency == .milliseconds(250))
  }

  @Test("--writes and --write-latency errors", arguments: [
    (["--writes", "on"], MockCLIError.invalidWrites("on")),
    (["--writes", "denied"], .invalidWrites("denied")),
    (["--writes", "denied:"], .invalidWrites("denied:")),
    (["--writes", "denied:bogus"], .invalidWrites("denied:bogus")),
    (["--writes", "Available"], .invalidWrites("Available")),
    (["--writes"], .missingValue(flag: "--writes")),
    (["--write-latency", "-1"], .invalidLatency("-1")),
    (["--write-latency", "60001"], .invalidLatency("60001")),
    (["--write-latency", "1.5"], .invalidLatency("1.5")),
    (["--write-latency", "slow"], .invalidLatency("slow")),
    (["--write-latency"], .missingValue(flag: "--write-latency")),
  ])
  func writeErrors(arguments: [String], expected: MockCLIError) {
    #expect(throws: expected) { try MockCLIOptions.parse(arguments) }
  }

  @Test("--writes and --write-latency error messages")
  func writeMessages() {
    #expect(MockCLIError.invalidWrites("on").description
      == "invalid writes mode 'on'; expected unsupported, available, denied:<reason>, denied:proxy or "
      + "denied:header-dropped")
    #expect(MockCLIError.invalidLatency("-1").description
      == "invalid write latency '-1': expected milliseconds from 0 to 60000")
  }

  @Test("MockOperation CLI names round-trip")
  func operationNames() {
    let all: [MockOperation] = [
      .overview, .alerts, .estate, .timeline, .historyEstate(query: nil), .historyEstate(query: "estate.liveness"),
      .historyTarget(query: nil), .historyTarget(query: "host.cpu.utilization"), .historyAlerts, .historyChecks,
    ]
    for operation in all { #expect(MockOperation(argument: operation.description) == operation) }
    for bad in ["", "Overview", "alerts:x", "history-target:", "history-alerts:x", "history"] {
      #expect(MockOperation(argument: bad) == nil, "\(bad)")
    }
    #expect(MockOperation.historyTarget(query: nil).contractOperation == ContractOperation.targetHistory.rawValue)
  }

  // MARK: Interactive commands

  @Test("Interactive command lines parse")
  func commands() {
    #expect(MockCLICommand(line: "notReady") == .condition(.notReady))
    #expect(MockCLICommand(line: "  incompatible.clientTooOld \n") == .condition(.incompatible(.clientTooOld)))
    #expect(MockCLICommand(line: "tick") == .tick(nil))
    #expect(MockCLICommand(line: "tick overview,alerts") == .tick([.overview, .alerts]))
    #expect(MockCLICommand(line: "tick overview,bogus") == .unknown("tick overview,bogus"))
    #expect(MockCLICommand(line: "tick overview,") == .unknown("tick overview,"))
    #expect(MockCLICommand(line: "status") == .status)
    #expect(MockCLICommand(line: "requests") == .requests)
    #expect(MockCLICommand(line: "help") == .help)
    #expect(MockCLICommand(line: "quit") == .quit)
    #expect(MockCLICommand(line: "   ") == .empty)
    #expect(MockCLICommand(line: "Quit") == .unknown("Quit"))
    #expect(MockCLICommand(line: "status now") == .unknown("status now"))
    #expect(MockCLICommand(line: "writes available") == .writes(.available))
    #expect(MockCLICommand(line: "writes unsupported") == .writes(.unsupported))
    #expect(MockCLICommand(line: "writes denied:proxy") == .writes(.denied(.proxy)))
    #expect(MockCLICommand(line: "writes denied:header-dropped") == .writes(.denied(.headerDropped)))
    #expect(MockCLICommand(line: "writes denied:silence-gone") == .writes(.denied(.refused(.silenceGone))))
    #expect(MockCLICommand(line: "writes bogus") == .unknown("writes bogus"))
    #expect(MockCLICommand(line: "writes") == .unknown("writes"))
    #expect(MockCLICommand(line: "latency 0") == .latency(0))
    #expect(MockCLICommand(line: "latency 60000") == .latency(60_000))
    #expect(MockCLICommand(line: "latency -1") == .unknown("latency -1"))
    #expect(MockCLICommand(line: "latency 60001") == .unknown("latency 60001"))
    #expect(MockCLICommand(line: "follows") == .follows)
    #expect(MockCLICommand(line: "follows all") == .unknown("follows all"))
  }

  @Test("Interactive commands drive a real server", .tags(.loopback), .timeLimit(.minutes(1)))
  func commandsRun() async throws {
    let server = try await MockServer.start(configuration: MockTestSupport.quiet)
    #expect(await MockCLICommand(line: "notReady").run(on: server) == "condition notReady")
    #expect(server.condition == .notReady)
    let before = server.currentTick
    let tickOutput = await MockCLICommand(line: "tick overview").run(on: server)
    #expect(server.currentTick.seq == before.seq + 1)
    #expect(tickOutput == "tick \(server.currentTick.id)")
    let status = await MockCLICommand(line: "status").run(on: server)
    #expect(status.contains("condition notReady"))
    #expect(status.contains("open streams 0"))
    #expect(status.contains("current tick \(server.currentTick.id)"))
    #expect(await MockCLICommand(line: "requests").run(on: server) == "")
    #expect(await MockCLICommand(line: "bogus").run(on: server) == "unknown command 'bogus'; type help")
    #expect(await MockCLICommand(line: "help").run(on: server) == MockCLIOptions.interactiveHelp)
    #expect(status.contains("writes unsupported"))
    #expect(status.contains("write latency 0"))
    #expect(await MockCLICommand(line: "writes denied:proxy").run(on: server) == "writes denied:proxy")
    #expect(await MockCLICommand(line: "latency 250").run(on: server) == "write latency 250")
    let changed = await MockCLICommand(line: "status").run(on: server)
    #expect(changed.contains("writes denied:proxy"))
    #expect(changed.contains("write latency 250"))
    #expect(await MockCLICommand(line: "follows").run(on: server) == "")
    await server.stop()
    #expect(await MockCLICommand(line: "follows").run(on: server) == MockServerError.stopped.description)
    #expect(await MockCLICommand(line: "normal").run(on: server) == MockServerError.stopped.description)
  }
}
