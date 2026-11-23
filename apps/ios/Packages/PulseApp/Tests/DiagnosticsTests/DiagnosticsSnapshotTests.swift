import Foundation
import Testing
import AppShell
import ConnectionStore
import PulseKit
@testable import Diagnostics

@Suite("Diagnostics snapshot")
struct DiagnosticsSnapshotTests {
  static let token = "‹address›"
  static let now = Date(timeIntervalSince1970: 1_795_132_800)
  static let version = AppVersionInfo(version: "0.1.0", build: "1")
  static let checkedAt = now.addingTimeInterval(-60)

  static func server(handshake: HandshakeRecord?) -> SavedServer {
    SavedServer(id: ServerID.make(), baseURL: URL(string: "https://pulse.example.com:8443")!,
                nickname: "Lab", lastHandshake: handshake)
  }

  static func make(
    active: SavedServer? = server(handshake: nil), capabilities: [ServerCapability] = [],
    state: ConnectionState? = nil, stateSince: Date? = nil, lastError: PulseError? = nil
  ) -> DiagnosticsSnapshot {
    DiagnosticsSnapshot.make(
      version: version, requirement: .current, active: active, savedHosts: ["pulse.example.com"],
      capabilities: capabilities, state: state, stateSince: stateSince, lastError: lastError, now: now,
      redactedToken: token)
  }

  @Test("Fixed inputs give the expected snapshot")
  func fixedInputs() {
    let record = HandshakeRecord(outcome: .known(.compatible), contract: ContractVersion(major: 1, minor: 1),
                                 capabilities: ["push"], at: Self.checkedAt)
    let state = ConnectionState.live(lastHeard: Self.now)
    let snapshot = Self.make(active: Self.server(handshake: record), capabilities: ["push"],
                             state: state, stateSince: Self.now.addingTimeInterval(-125),
                             lastError: .unreachable(.refused))
    #expect(snapshot == DiagnosticsSnapshot(
      appVersion: Self.version,
      requiredContract: "1.0",
      serverNickname: "Lab",
      handshake: .init(presentation: record.presentation, serverContract: "1.1", checkedAt: Self.checkedAt),
      capabilities: ["push"],
      statePresentation: state.presentation,
      stateDetail: nil,
      timeInState: .seconds(125),
      lastError: .init(caseName: "unreachable", cause: "refused")))
  }

  @Test("No active server gives no server facts")
  func noActiveServer() {
    let snapshot = Self.make(active: nil, capabilities: ["push"])
    #expect(snapshot.serverNickname == nil)
    #expect(snapshot.handshake == nil)
    #expect(snapshot.capabilities.isEmpty)
    #expect(snapshot.statePresentation == nil)
    #expect(snapshot.timeInState == nil)
    #expect(snapshot.lastError == nil)
    #expect(snapshot.requiredContract == ContractRequirement.current.headerValue)
  }

  @Test("A record without a contract reports none")
  func recordWithoutContract() {
    let record = HandshakeRecord(outcome: .known(.serverTooOld), contract: nil, capabilities: [], at: Self.checkedAt)
    let snapshot = Self.make(active: Self.server(handshake: record))
    #expect(snapshot.handshake?.serverContract == nil)
    #expect(snapshot.handshake?.presentation == record.presentation)
  }

  @Test("Time in state is now minus stateSince, clamped at zero")
  func timeInState() {
    #expect(Self.make(stateSince: Self.now.addingTimeInterval(-2.5)).timeInState == .seconds(2.5))
    #expect(Self.make(stateSince: Self.now).timeInState == .zero)
    #expect(Self.make(stateSince: Self.now.addingTimeInterval(30)).timeInState == .zero)
    #expect(Self.make(stateSince: nil).timeInState == nil)
  }

  @Test("Capabilities are sorted and deduplicated")
  func capabilities() {
    #expect(Self.make(capabilities: ["push", "alerts", "push", "estate"]).capabilities == ["alerts", "estate", "push"])
    #expect(Self.make(capabilities: []).capabilities.isEmpty)
  }

  static let errorRows: [(PulseError, String, String)] = [
    (.unreachable(.noRoute), "unreachable", "noRoute"),
    (.unreachable(.dns), "unreachable", "dns"),
    (.unreachable(.refused), "unreachable", "refused"),
    (.unreachable(.lost), "unreachable", "lost"),
    (.unreachable(.offline), "unreachable", "offline"),
    (.timeout, "timeout", ""),
    (.certificateUntrusted, "certificateUntrusted", ""),
    (.nonPulse(.redirect(status: 302)), "nonPulse", "redirect 302"),
    (.nonPulse(.unauthorized(status: 401)), "nonPulse", "unauthorized 401"),
    (.nonPulse(.notJSON(contentType: "text/html")), "nonPulse", "notJSON text/html"),
    (.nonPulse(.notJSON(contentType: nil)), "nonPulse", "notJSON none"),
    (.notReady, "notReady", "NOT_READY"),
    (.server(status: 500, code: .unknown("SOURCE_UNAVAILABLE"), message: "upstream failed", retryAfter: nil),
     "server", "500 SOURCE_UNAVAILABLE: upstream failed"),
    (.server(status: 503, code: .known(.apiNotFound), message: "busy", retryAfter: .seconds(30)),
     "server", "503 API_NOT_FOUND: busy retryAfter=30s"),
    (.bundle(kind: .known(.missing), message: "no bundle"), "bundle", "missing: no bundle"),
    (.decoding(DecodingDiagnostics(operation: .overview, codingPath: "hosts[3].status", kind: "typeMismatch(Int)")),
     "decoding", "GET /api/overview: typeMismatch(Int) at hosts[3].status"),
    (.incompatible(.serverTooOld), "incompatible", "server-too-old"),
    (.incompatible(.clientTooOld), "incompatible", "client-too-old"),
    (.cancelled, "cancelled", ""),
  ]

  @Test("Every PulseError case maps to its case name and cause", arguments: errorRows)
  func errorMapping(_ error: PulseError, caseName: String, cause: String) {
    #expect(error.diagnosticParts.caseName == caseName)
    #expect(error.diagnosticParts.cause == cause)
    #expect(Self.make(lastError: error).lastError == .init(caseName: caseName, cause: cause))
  }

  @Test("An error cause is address-redacted")
  func errorCauseRedacted() {
    let error = PulseError.server(status: 502, code: .unknown("SOURCE_UNAVAILABLE"),
                                  message: "upstream https://web-01.example.com/api, pulse.example.com and 127.0.0.1",
                                  retryAfter: nil)
    let cause = Self.make(lastError: error).lastError?.cause
    #expect(cause == "502 SOURCE_UNAVAILABLE: upstream ‹address›, ‹address› and ‹address›")
  }

  @Test("State details for unhealthy and server-starting states")
  func stateDetails() {
    #expect(Self.make(state: .serverUnhealthy(reason: .bundle(kind: "missing", message: "no bundle at 192.0.2.4")))
      .stateDetail == "missing: no bundle at ‹address›")
    #expect(Self.make(state: .serverUnhealthy(reason: .api(code: "CYCLE_BUILD_FAILED", message: "boom")))
      .stateDetail == "CYCLE_BUILD_FAILED: boom")
    #expect(Self.make(state: .serverUnhealthy(reason: .decoding)).stateDetail == "decoding")
    #expect(Self.make(state: .serverUnhealthy(reason: .nonPulse)).stateDetail
      == "The server responded with an authentication or non-Pulse page")
    #expect(Self.make(state: .loading(serverStarting: true)).stateDetail == "Server is starting")
  }

  static let statesWithoutDetail: [ConnectionState] = [
    .loading(serverStarting: false), .live(lastHeard: now), .stale(lastHeard: now), .unreachable,
    .certificateNotTrusted, .incompatible(.updateApp), .incompatible(.updateServer),
  ]

  @Test("Other states carry no detail but a presentation", arguments: statesWithoutDetail)
  func noDetail(_ state: ConnectionState) {
    let snapshot = Self.make(state: state)
    #expect(snapshot.stateDetail == nil)
    #expect(snapshot.statePresentation == state.presentation)
  }

  static func withReadFailures(_ entries: [ReadFailureLog.Entry]) -> DiagnosticsSnapshot {
    DiagnosticsSnapshot.make(
      version: version, requirement: .current, active: server(handshake: nil), savedHosts: ["pulse.example.com"],
      capabilities: [], state: nil, stateSince: nil, lastError: nil, now: now,
      redactedToken: token, readFailures: entries)
  }

  @Test("Read failures map view and history entries to rows")
  func readFailuresMapped() {
    let viewAt = Self.now.addingTimeInterval(-5)
    let historyAt = Self.now.addingTimeInterval(-10)
    let entries = [
      ReadFailureLog.Entry(source: .view(.alerts), screen: "alerts.firing",
                           error: .server(status: 500, code: .unknown("SOURCE_UNAVAILABLE"), message: "down",
                                          retryAfter: nil),
                           at: viewAt),
      ReadFailureLog.Entry(source: .history("host.cpu.utilization"), screen: "targetDetail",
                           error: .timeout, at: historyAt),
    ]
    let rows = Self.withReadFailures(entries).readFailures
    #expect(rows == [
      .init(id: "view.alerts", source: "alerts", isHistory: false, screen: "alerts.firing", caseName: "server",
            cause: "500 SOURCE_UNAVAILABLE: down", at: viewAt),
      .init(id: "history.host.cpu.utilization", source: "host.cpu.utilization", isHistory: true,
            screen: "targetDetail", caseName: "timeout", cause: "", at: historyAt),
    ])
  }

  @Test("A read failure cause is address-redacted")
  func readFailureCauseRedacted() {
    let error = PulseError.server(status: 503, code: .known(.historyOverloaded),
                                  message: "busy at https://pulse.example.com:8443/x and 192.0.2.7",
                                  retryAfter: .seconds(1))
    let entry = ReadFailureLog.Entry(source: .history("alerts"), screen: "timeline", error: error, at: Self.now)
    let cause = Self.withReadFailures([entry]).readFailures.first?.cause ?? ""
    #expect(cause.components(separatedBy: Self.token).count - 1 == 2)
    #expect(!cause.contains("pulse.example.com"))
    #expect(!cause.contains("192.0.2.7"))
    #expect(cause == "503 HISTORY_OVERLOADED: busy at ‹address› and ‹address› retryAfter=1s")
  }

  @Test("Read failure rows keep the given order")
  func readFailuresKeepOrder() {
    let entries = [
      ReadFailureLog.Entry(source: .view(.overview), screen: "overview", error: .timeout,
                           at: Self.now.addingTimeInterval(-1)),
      ReadFailureLog.Entry(source: .history("checks"), screen: "targetDetail", error: .timeout,
                           at: Self.now.addingTimeInterval(-2)),
      ReadFailureLog.Entry(source: .view(.estate), screen: "estate.inventory", error: .timeout,
                           at: Self.now.addingTimeInterval(-3)),
    ]
    let ids = Self.withReadFailures(entries).readFailures.map(\.id)
    #expect(ids == ["view.overview", "history.checks", "view.estate"])
  }

  @Test("make without read failures gives no rows")
  func readFailuresEmptyByDefault() {
    #expect(Self.make().readFailures.isEmpty)
  }

  @MainActor
  @Test("The model reads the store: no servers gives an empty snapshot and no retry")
  func modelWithEmptyStore() async {
    let store = ConnectionStore.inMemory()
    let model = DiagnosticsModel(store: store, version: Self.version)
    let snapshot = model.snapshot(now: Self.now)
    #expect(snapshot.serverNickname == nil)
    #expect(snapshot.appVersion == Self.version)
    #expect(snapshot.requiredContract == "1.0")
    #expect(!model.canRetry)
  }
}
