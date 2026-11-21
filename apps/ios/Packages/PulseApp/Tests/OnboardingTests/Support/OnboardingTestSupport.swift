import ConnectionStore
import Foundation
import PulseKit
import Synchronization
@testable import Onboarding

/// An `AddServerStore` that records calls and returns scripted outcomes.
@MainActor
final class FakeStore: AddServerStore {
  struct AddCall: Equatable {
    let baseURL: URL
    let nickname: String?
    let handshake: HandshakeRecord?
    let activate: Bool
  }

  var servers: [SavedServer] = []
  var active: SavedServer?
  private(set) var addCalls: [AddCall] = []
  private(set) var switchCalls: [ServerID] = []
  /// When set, the next `add` returns `.alreadySaved` with this id.
  var nextAlreadySaved: ServerID?
  /// When set, the next `add` throws.
  var nextError: StoreError?

  init(servers: [SavedServer] = [], activeIndex: Int? = nil) {
    self.servers = servers
    self.active = activeIndex.map { servers[$0] }
  }

  func add(baseURL: URL, nickname: String?, handshake: HandshakeRecord?, activate: Bool)
    async throws(StoreError) -> AddServerOutcome {
    addCalls.append(AddCall(baseURL: baseURL, nickname: nickname, handshake: handshake, activate: activate))
    if let error = nextError { nextError = nil; throw error }
    if let id = nextAlreadySaved { nextAlreadySaved = nil; return .alreadySaved(id) }
    let server = SavedServer(id: .make(), baseURL: baseURL, nickname: baseURL.host() ?? "", lastHandshake: handshake)
    servers.append(server)
    if activate { active = server }
    return .saved(server.id)
  }

  func switchTo(_ id: ServerID) async {
    switchCalls.append(id)
    active = servers.first { $0.id == id }
  }
}

/// A `ServerProbe` with a scripted result and a call counter. With `suspendUntilCancelled`, the probe waits until
/// its task is cancelled and then throws `.cancelled`.
final class FakeProbe: ServerProbe {
  private let state: Mutex<(result: Result<SessionPayload, PulseError>, calls: [URL])>
  private let suspended: Bool

  init(_ result: Result<SessionPayload, PulseError>, suspendUntilCancelled: Bool = false) {
    state = Mutex((result: result, calls: []))
    suspended = suspendUntilCancelled
  }

  var calls: [URL] { state.withLock { $0.calls } }

  func session(at baseURL: URL) async throws(PulseError) -> SessionPayload {
    let result = state.withLock { s -> Result<SessionPayload, PulseError> in
      s.calls.append(baseURL)
      return s.result
    }
    if suspended {
      do { try await Task.sleep(for: .seconds(3600)) } catch { throw .cancelled }
    }
    return try result.get()
  }
}

enum OnboardingFixtures {
  static let at = Date(timeIntervalSince1970: 1_795_132_800)
  static let base = URL(string: "https://pulse.example.com")!
  static let other = URL(string: "https://other.example.com")!

  static func session(major: Int = 1, minor: Int = 0, capabilities: [String] = ["push"],
                      contract: Bool = true) -> SessionPayload {
    SessionPayload(
      authMode: .known(.none),
      capabilities: SessionCapabilities(ack: false, proposeEstateEdit: false, silence: false),
      contract: contract ? SessionContract(major: major, minor: minor, capabilities: capabilities) : nil,
      identity: nil)
  }

  static func saved(_ url: URL, nickname: String = "Saved") -> SavedServer {
    SavedServer(id: .make(), baseURL: url, nickname: nickname, lastHandshake: nil)
  }

  static func link(_ url: URL = base, extras: [String: String] = [:]) -> ConnectLink {
    var components = URLComponents()
    components.scheme = "pulse"
    components.host = "connect"
    components.queryItems = [URLQueryItem(name: "v", value: "1"), URLQueryItem(name: "url", value: url.absoluteString)]
      + extras.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
    guard case .success(let link) = ConnectLink.parse(components.string!) else { fatalError("fixture link invalid") }
    return link
  }

  @MainActor
  static func pipeline(_ store: FakeStore, _ probe: FakeProbe) -> AddServerPipeline {
    AddServerPipeline(store: store, probe: probe, now: { at })
  }
}
