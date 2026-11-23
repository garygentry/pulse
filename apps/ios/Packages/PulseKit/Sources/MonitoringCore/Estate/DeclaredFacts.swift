import Foundation
import PulseKit

/// One term/value pair of the Declared section. `term` is a copy key; `value` is server text or a copy key.
public struct DeclaredFact: Sendable, Equatable, Identifiable {
  public var id: String { term.rawValue }
  public let term: DeclaredTerm
  public let value: DeclaredValue

  public init(term: DeclaredTerm, value: DeclaredValue) {
    self.term = term
    self.value = value
  }
}

/// Declared-fact terms, in the web entity page's order.
public enum DeclaredTerm: String, Sendable {
  case host, collectionClass, addresses, service, kind
  case exporterPorts, cadvisor, heartbeat, deliveryForm, commandSignals
  case apiEndpoint, credential, api
  case probeKind, probeTarget, probeExpects
  case managed, deepHealth, ingress, healthEndpoint, healthMetrics, healthCredential, backupFreshness
}

/// A declared fact's value.
public enum DeclaredValue: Sendable, Equatable {
  /// Server text, shown as received.
  case text(String)
  /// A list the screen joins with ", " (addresses, exporter ports, health metrics).
  case list([String])
  case yesNo(Bool)
  /// Copy keys: "none", "not configured", "not declared".
  case none, notConfigured, notDeclared
  /// `"<signal> within <threshold> (checked every <interval>[, with delivery command])"` parts.
  case backupFreshness(signal: String, threshold: String, interval: String, hasCommand: Bool)
  /// Command signals, in declared order.
  case commandSignals([CommandSignalFact])
}

/// One declared command signal: name, interval, command and the credential's display text.
public struct CommandSignalFact: Sendable, Equatable {
  public let name, interval, command: String
  /// `CredentialText.display` of the signal's credential; `nil` when it has none.
  public let credential: String?

  public init(name: String, interval: String, command: String, credential: String?) {
    self.name = name
    self.interval = interval
    self.command = command
    self.credential = credential
  }
}

/// The Declared section of target detail, ported from the web entity page. Credentials appear only as display text.
public enum DeclaredFacts {
  /// Identity (Host, Collection class, Addresses or none) then the class detail: managed-linux → Exporter ports,
  /// cAdvisor, Heartbeat, Delivery form, Command signals; hypervisor-api → API endpoint, Credential; nas-api → API
  /// "not configured" without an endpoint, else API endpoint and Credential; probe-only → Probe kind, target and
  /// expects. Excluded and unknown classes have no detail.
  public static func host(_ host: EstateHost) -> [DeclaredFact] {
    var facts: [DeclaredFact] = [
      .init(term: .host, value: .text(host.name)),
      .init(term: .collectionClass, value: .text(host.collectionClass.rawValue)),
      .init(term: .addresses, value: list(host.addresses)),
    ]
    switch host.detail {
    case .managedLinux(let detail):
      facts += [
        .init(term: .exporterPorts, value: list(detail.exporterPorts.map(String.init))),
        .init(term: .cadvisor, value: .yesNo(detail.cadvisor)),
        .init(term: .heartbeat, value: .yesNo(detail.heartbeat)),
        .init(term: .deliveryForm, value: .text(detail.deliveryForm.rawValue)),
        .init(term: .commandSignals, value: detail.commandSignals.isEmpty ? .none : .commandSignals(
          detail.commandSignals.map {
            CommandSignalFact(name: $0.name, interval: $0.interval, command: $0.command,
                              credential: CredentialText.display($0.credential))
          })),
      ]
    case .hypervisorAPI(let endpoint, let credential):
      facts += [.init(term: .apiEndpoint, value: .text(endpoint)), .init(term: .credential, value: credentialValue(credential))]
    case .nasAPI(let endpoint, let credential):
      if let endpoint {
        facts += [.init(term: .apiEndpoint, value: .text(endpoint)), .init(term: .credential, value: credentialValue(credential))]
      } else {
        facts.append(.init(term: .api, value: .notConfigured))
      }
    case .probeOnly(let probe):
      facts += [
        .init(term: .probeKind, value: .text(probe.kind)),
        .init(term: .probeTarget, value: .text(probe.target)),
        .init(term: .probeExpects, value: probe.expect.map(DeclaredValue.text) ?? .none),
      ]
    case .excluded, .unknown:
      break
    }
    return facts
  }

  /// Identity (Service, Host, Kind) then Managed, Deep health, Ingress (when declared), the deep-health detail
  /// (Health endpoint, Health metrics or none, Health credential) when present, and Backup freshness (not declared
  /// when absent).
  public static func service(_ service: EstateService) -> [DeclaredFact] {
    var facts: [DeclaredFact] = [
      .init(term: .service, value: .text(service.name)),
      .init(term: .host, value: .text(service.host)),
      .init(term: .kind, value: .text(service.kind)),
      .init(term: .managed, value: .yesNo(service.managed)),
      .init(term: .deepHealth, value: .yesNo(service.deepHealth)),
    ]
    if let ingress = service.ingressUrl { facts.append(.init(term: .ingress, value: .text(ingress))) }
    if let detail = service.deepHealthDetail {
      facts += [
        .init(term: .healthEndpoint, value: .text(detail.endpoint)),
        .init(term: .healthMetrics, value: list(detail.metrics)),
        .init(term: .healthCredential, value: credentialValue(detail.credential)),
      ]
    }
    let backup: DeclaredValue = service.backupFreshness.map {
      .backupFreshness(signal: $0.signal, threshold: $0.threshold, interval: $0.interval, hasCommand: $0.hasCommand)
    } ?? .notDeclared
    facts.append(.init(term: .backupFreshness, value: backup))
    return facts
  }

  private static func list(_ items: [String]) -> DeclaredValue { items.isEmpty ? .none : .list(items) }

  private static func credentialValue(_ ref: CredentialRef?) -> DeclaredValue {
    CredentialText.display(ref).map(DeclaredValue.text) ?? .none
  }
}
