import Foundation
import PulseKit
import Testing
@testable import ConnectionStore

/// Every event against every status × handshake phase × stream phase: each pair matches a row of the transition
/// table or leaves the machine unchanged, and stale generations are always ignored.
@Suite("Connection machine exhaustive")
struct ConnectionMachineExhaustiveTests {
  typealias F = MachineFixtures
  typealias M = ConnectionMachine

  static let statuses: [M.Status] = [
    .loading(serverStarting: false), .loading(serverStarting: true), .live, .stale, .failure(.unreachable),
    .failure(.certificateNotTrusted), .failure(.unhealthy(.decoding)), .failure(.unhealthy(.nonPulse)),
    .incompatible(.updateApp), .incompatible(.updateServer),
  ]
  static let handshakes: [M.HandshakePhase] = [
    .none, .inFlight(.activation), .inFlight(.foreground), .inFlight(.retry), .inFlight(.operatorRetry),
    .inFlight(.decodeCheck), .compatible,
  ]

  /// Every `ConnectionEvent` case, with every result/outcome/signal/timer variant the table distinguishes.
  static func events(_ g: Generation) -> [ConnectionEvent] {
    let errors: [PulseError] = [
      .cancelled, .notReady, .unreachable(.refused), .unreachable(.lost), .timeout, .certificateUntrusted,
      .nonPulse(.redirect(status: 302)), .server(status: 500, code: .known(.cycleBuildFailed), message: "m", retryAfter: .seconds(30)),
      .bundle(kind: .known(.missing), message: "m"), F.decodeError, .incompatible(.serverTooOld),
    ]
    var events: [ConnectionEvent] = [
      .activate(g.next()), .foreground(g.next()), .background, .operatorRetry, .pathChanged,
      .handshakeCompleted(g, .compatible(capabilities: F.caps)), .handshakeCompleted(g, .incompatible(.updateApp)),
      .handshakeCompleted(g, .incompatible(.updateServer)),
      .readCompleted(g, .overview, .succeeded(hasETag: true)), .readCompleted(g, .overview, .succeeded(hasETag: false)),
      .readCompleted(g, .alerts, .succeeded(hasETag: false)),
      .stream(g, .opened), .stream(g, .tick(id: "9:1", LiveTick(identities: ["overview": "new"]))),
      .stream(g, .heartbeat), .stream(g, .retry(.seconds(4))), .stream(g, .closed(.serverClosed)),
      .stream(g, .closed(.cancelled)),
    ]
    for error in errors {
      events.append(.handshakeCompleted(g, .failed(error)))
      events.append(.readCompleted(g, .overview, .failed(error)))
      events.append(.stream(g, .closed(.failed(error))))
    }
    events += TimerID.allCases.map { .timerFired(g, $0) }
    return events
  }

  /// The table's guard for `event` in `m`'s phase: `true` when some row applies.
  static func applies(_ event: ConnectionEvent, to m: M) -> Bool {
    let failing: Bool = switch m.status {
    case .failure, .incompatible: true
    default: false
    }
    switch event {
    case .activate, .foreground, .background: return true
    case .operatorRetry, .pathChanged: return m.isForeground
    case .handshakeCompleted:
      if case .inFlight = m.handshake { return true }
      return false
    case .readCompleted: return m.handshake == .compatible && !failing
    case .stream: return m.stream != .closed && m.stream != .pendingOpen
    case .timerFired(_, let id):
      switch id {
      case .stale:
        if case .loading = m.status { return true }
        return m.status == .live
      case .retry: return failing || (m.status == .loading(serverStarting: true) && m.handshake == .none)
      case .readRetry: return m.handshake == .compatible && m.status == .loading(serverStarting: true)
      case .streamOpen: return m.handshake == .compatible && m.stream == .pendingOpen
      case .handshakeWatchdog:
        if case .inFlight = m.handshake { return true }
        return false
      }
    }
  }

  static func machine(_ status: M.Status, _ handshake: M.HandshakePhase, _ stream: M.StreamPhase, hasData: Bool) -> M {
    F.forced(
      status: status, handshake: handshake, stream: stream, hasData: hasData, lastHeard: hasData ? F.at(0) : nil,
      lastDataAt: hasData ? F.at(0) : nil,
      lastFailure: .init(error: .timeout, at: F.at(0), retryAfter: nil), disconnectAt: F.at(0), lastEventID: "1:1",
      lastIdentities: [.overview: "old"])
  }

  static func isLogDrop(_ action: ConnectionEffect.Action) -> Bool { F.isDrop(action) }

  @Test("Every state × event yields a defined result")
  func everyPairIsDefined() {
    var checked = 0
    for status in Self.statuses {
      for handshake in Self.handshakes {
        for stream in M.StreamPhase.allCases {
          for hasData in [false, true] {
            for event in Self.events(F.g1) {
              var m = Self.machine(status, handshake, stream, hasData: hasData)
              let before = m
              let effects = m.handle(event, now: F.at(20))
              let actions = effects.map(\.action)
              let label = "\(status) \(handshake) \(stream) data=\(hasData) \(event)"

              // Every effect carries the generation in force after the event.
              #expect(effects.allSatisfy { $0.generation == m.generation }, "\(label)")

              // Exactly one transition log, last, iff the kind changed.
              let transitions = actions.filter { if case .log(.transition) = $0 { true } else { false } }
              if before.stateKind != m.stateKind {
                #expect(transitions == [F.transition(before.stateKind, m.stateKind, event.name)], "\(label)")
                #expect(actions.last == transitions.first, "\(label)")
              } else {
                #expect(transitions.isEmpty, "\(label)")
              }

              // A pair no row covers is a no-op (at most a drop log).
              if !Self.applies(event, to: before) {
                #expect(m.snapshot == before.snapshot, "\(label)")
                #expect(actions.allSatisfy(Self.isLogDrop), "\(label)")
              }

              // A held instance is never replaced to reconnect.
              let held = [.connecting, .open, .reconnecting].contains(before.stream)
              switch event {
              case .activate, .foreground, .background: break
              default:
                if held {
                  #expect(!actions.contains { if case .openStream = $0 { true } else { false } }, "\(label)")
                }
              }

              // Entering incompatible: no read and no stream open.
              if case .incompatible = m.status, before.stateKind != "incompatible" {
                #expect(!actions.contains { if case .fetch = $0 { true } else { false } }, "\(label)")
                #expect(!actions.contains { if case .openStream = $0 { true } else { false } }, "\(label)")
              }

              // Projection never traps, and `isFailure` matches the status.
              let failing: Bool = switch m.status {
              case .failure, .incompatible: true
              default: false
              }
              #expect(m.state.isFailure == failing, "\(label)")
              checked += 1
            }
          }
        }
      }
    }
    #expect(checked == Self.statuses.count * Self.handshakes.count * 5 * 2 * Self.events(F.g1).count)
  }

  @Test("A result from a stale generation changes nothing in any phase")
  func staleGenerationsAreIgnored() {
    let results = Self.events(Generation.initial).filter { $0.resultGeneration != nil }
    #expect(!results.isEmpty)
    for status in Self.statuses {
      for handshake in Self.handshakes {
        for stream in M.StreamPhase.allCases {
          for event in results {
            var m = Self.machine(status, handshake, stream, hasData: true)
            let before = m.snapshot
            let actions = F.actions(m.handle(event, now: F.at(20)))
            #expect(actions.count == 1 && actions.allSatisfy(Self.isLogDrop), "\(status) \(event)")
            #expect(m.snapshot == before, "\(status) \(handshake) \(stream) \(event)")
          }
        }
      }
    }
  }

  @Test("A result in the background changes nothing in any phase")
  func backgroundResultsAreIgnored() {
    let results = Self.events(F.g1).filter { $0.resultGeneration != nil }
    for status in Self.statuses {
      for handshake in Self.handshakes {
        for stream in M.StreamPhase.allCases {
          var base = Self.machine(status, handshake, stream, hasData: true)
          base.force(isForeground: false)
          for event in results + [.operatorRetry, .pathChanged] {
            var m = base
            let actions = F.actions(m.handle(event, now: F.at(20)))
            #expect(actions.allSatisfy(Self.isLogDrop), "\(status) \(event)")
            #expect(m.snapshot == base.snapshot, "\(status) \(handshake) \(stream) \(event)")
          }
        }
      }
    }
  }
}
