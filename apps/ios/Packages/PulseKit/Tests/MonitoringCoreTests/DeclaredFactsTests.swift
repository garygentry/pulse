import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

/// Pins the web entity page's declared-fact rules (identity facts, then the class or service detail facts), which
/// the parity generator cannot import because they return markup.
@Suite("DeclaredFacts")
struct DeclaredFactsTests {
  static func host(_ index: Int, edit: ((inout [String: Any]) -> Void)? = nil) throws -> EstateHost {
    let payload = try EstateBuilders.edited { object in
      if let edit { EstateBuilders.editEstate(&object, "hosts", at: index, edit) }
    }
    return payload.estate.hosts[index]
  }

  static func service(_ index: Int) throws -> EstateService {
    try EstateBuilders.fixture("typical").estate.services[index]
  }

  @Test("managed-linux: identity then ports, cAdvisor, heartbeat, delivery form, command signals")
  func managedLinux() throws {
    let facts = DeclaredFacts.host(try Self.host(0))
    #expect(facts.map(\.term) == [.host, .collectionClass, .addresses, .exporterPorts, .cadvisor, .heartbeat,
                                  .deliveryForm, .commandSignals])
    #expect(facts[0].value == .text("host-001.example.net"))
    #expect(facts[1].value == .text("managed-linux"))
    #expect(facts[2].value == .list(["192.0.2.1", "2001:db8::1"]))
    #expect(facts[3].value == .list(["9100"]))
    #expect(facts[4].value == .yesNo(true))
    #expect(facts[6].value == .text("compose"))
    let signals: [CommandSignalFact] = [
      .init(name: "data-disk-used", interval: "5m", command: "df --output=pcent /var/lib/pulse", credential: nil),
      .init(name: "queue-stats", interval: "1m", command: "/var/lib/pulse/bin/queue-stats --format prometheus",
            credential: nil),
    ]
    #expect(facts[7].value == .commandSignals(signals))
  }

  @Test("managed-linux with no ports, no addresses and no command signals shows none")
  func managedLinuxEmpty() throws {
    let host = try Self.host(0) { host in
      host["addresses"] = [String]()
      var detail = host["detail"] as? [String: Any] ?? [:]
      detail["exporterPorts"] = [Int]()
      detail["commandSignals"] = [Any]()
      host["detail"] = detail
    }
    let facts = DeclaredFacts.host(host)
    #expect(facts[2].value == .none)
    #expect(facts[3].value == .none)
    #expect(facts[7].value == .none)
  }

  @Test("A command signal credential appears as its display text")
  func commandSignalCredential() throws {
    let host = try Self.host(0) { host in
      var detail = host["detail"] as? [String: Any] ?? [:]
      var signals = detail["commandSignals"] as? [[String: Any]] ?? []
      signals[0]["credential"] = ["display": "op://vault/queue/token", "kind": "op"]
      detail["commandSignals"] = signals
      host["detail"] = detail
    }
    let facts = DeclaredFacts.host(host)
    guard case .commandSignals(let signals) = facts[7].value else {
      Issue.record("expected command signals")
      return
    }
    #expect(signals[0].credential == "op://vault/queue/token")
    #expect(signals[1].credential == nil)
  }

  @Test("hypervisor-api: identity then API endpoint and credential display")
  func hypervisorAPI() throws {
    let facts = DeclaredFacts.host(try Self.host(1))
    #expect(facts.map(\.term) == [.host, .collectionClass, .addresses, .apiEndpoint, .credential])
    #expect(facts[3].value == .text("https://host-002.example.net:8006"))
    #expect(facts[4].value == .text("op://vault/hypervisor/token"))
  }

  @Test("nas-api without an endpoint: API not configured")
  func nasAPIWithoutEndpoint() throws {
    let facts = DeclaredFacts.host(try Self.host(2))
    #expect(facts.map(\.term) == [.host, .collectionClass, .addresses, .api])
    #expect(facts[3].value == .notConfigured)
  }

  @Test("nas-api with an endpoint: API endpoint and credential (none when absent)")
  func nasAPIWithEndpoint() throws {
    let host = try Self.host(2) { $0["detail"] = ["apiEndpoint": "https://nas.example.com", "credential": NSNull()] }
    let facts = DeclaredFacts.host(host)
    #expect(facts.map(\.term) == [.host, .collectionClass, .addresses, .apiEndpoint, .credential])
    #expect(facts[3].value == .text("https://nas.example.com"))
    #expect(facts[4].value == .none)
  }

  @Test("probe-only: probe kind, target and expects (none when absent)")
  func probeOnly() throws {
    let facts = DeclaredFacts.host(try Self.host(3))
    #expect(facts.map(\.term) == [.host, .collectionClass, .addresses, .probeKind, .probeTarget, .probeExpects])
    #expect(facts[3].value == .text("tcp"))
    #expect(facts[4].value == .text("192.0.2.4:22"))
    #expect(facts[5].value == .none)
  }

  @Test("excluded and an unknown class have identity facts only")
  func excludedAndUnknown() throws {
    let excluded = DeclaredFacts.host(try Self.host(4))
    #expect(excluded.map(\.term) == [.host, .collectionClass, .addresses])
    let unknown = DeclaredFacts.host(try Self.host(4) { $0["collectionClass"] = "future-class" })
    #expect(unknown.map(\.term) == [.host, .collectionClass, .addresses])
    #expect(unknown[1].value == .text("future-class"))
  }

  @Test("Service with ingress and deep-health detail")
  func serviceDeepHealth() throws {
    let facts = DeclaredFacts.service(try Self.service(0))
    #expect(facts.map(\.term) == [.service, .host, .kind, .managed, .deepHealth, .ingress, .healthEndpoint,
                                  .healthMetrics, .healthCredential, .backupFreshness])
    #expect(facts[1].value == .text("host-001.example.net"))
    #expect(facts[5].value == .text("https://svc-001.example.com"))
    #expect(facts[6].value == .text("https://svc-001.example.com/healthz"))
    #expect(facts[7].value == .list(["db", "queue"]))
    #expect(facts[8].value == .none)
    #expect(facts[9].value == .notDeclared)
  }

  @Test("Service backup freshness present, no ingress")
  func serviceBackupFreshness() throws {
    let facts = DeclaredFacts.service(try Self.service(1))
    #expect(facts.map(\.term) == [.service, .host, .kind, .managed, .deepHealth, .backupFreshness])
    #expect(facts[5].value == .backupFreshness(signal: "svc-002-backup", threshold: "26h", interval: "15m",
                                               hasCommand: true))
  }

  @Test("Service with no detail: backup freshness not declared")
  func servicePlain() throws {
    let facts = DeclaredFacts.service(try Self.service(2))
    #expect(facts.map(\.term) == [.service, .host, .kind, .managed, .deepHealth, .backupFreshness])
    #expect(facts[3].value == .yesNo(false))
    #expect(facts[5].value == .notDeclared)
  }

  @Test("A health credential appears only as its display text")
  func healthCredential() throws {
    let payload = try EstateBuilders.edited { object in
      EstateBuilders.editEstate(&object, "services", at: 0) { service in
        var detail = service["deepHealthDetail"] as? [String: Any] ?? [:]
        detail["credential"] = ["display": "op://vault/health/token", "kind": "op"]
        service["deepHealthDetail"] = detail
      }
    }
    let facts = DeclaredFacts.service(payload.estate.services[0])
    #expect(facts[8].value == .text("op://vault/health/token"))
  }

  @Test("Fact ids are unique within a list")
  func uniqueIDs() throws {
    let payload = try EstateBuilders.fixture("typical")
    for host in payload.estate.hosts {
      let ids = DeclaredFacts.host(host).map(\.id)
      #expect(Set(ids).count == ids.count)
    }
    for service in payload.estate.services {
      let ids = DeclaredFacts.service(service).map(\.id)
      #expect(Set(ids).count == ids.count)
    }
  }
}
