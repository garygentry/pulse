import Foundation
import PulseKit
import Testing
@testable import GlanceCore

@Suite struct MirroredCompatibilityTests {
  static let at = Date(timeIntervalSince1970: 1_800_000_000)

  static func handshake(_ outcome: String, _ contract: ContractVersion?,
                        capabilities: [ServerCapability] = []) -> MirroredHandshake {
    MirroredHandshake(outcome: outcome, contract: contract, capabilities: capabilities, at: at)
  }

  @Test func outcomeNamesAreLiteral() {
    #expect(MirroredHandshake.OutcomeName.compatible == "compatible")
    #expect(MirroredHandshake.OutcomeName.serverTooOld == "serverTooOld")
    #expect(MirroredHandshake.OutcomeName.clientTooOld == "clientTooOld")
  }

  static let contracts: [ContractVersion?] = [
    nil, ContractVersion(major: 0, minor: 9), ContractVersion(major: 1, minor: 0), ContractVersion(major: 1, minor: 2),
    ContractVersion(major: 1, minor: 5), ContractVersion(major: 2, minor: 0),
  ]
  static let requirements: [ContractRequirement] = [
    .current, ContractRequirement(major: 1, minMinor: 2), ContractRequirement(major: 2, minMinor: 0),
  ]

  @Test(arguments: contracts, requirements)
  func compatibleOutcomeAgreesWithDecide(_ contract: ContractVersion?, _ client: ContractRequirement) {
    let caps: [ServerCapability] = [KnownCapability.push, KnownCapability.writes]
    let session = SessionPayload(
      authMode: .known(.proxyHeader),
      capabilities: SessionCapabilities(ack: true, proposeEstateEdit: true, silence: true),
      contract: contract.map { SessionContract(major: $0.major, minor: $0.minor, capabilities: caps) },
      identity: SessionIdentity(displayName: "Example User", source: "proxy", subject: "user@example.com"))
    let mirrored = Self.handshake(MirroredHandshake.OutcomeName.compatible, contract, capabilities: caps)
    #expect(mirrored.compatibility(client: client) == Compatibility.decide(client: client, session: session))
  }

  @Test(arguments: contracts)
  func incompatibleOutcomesMapDirectly(_ contract: ContractVersion?) {
    #expect(Self.handshake("serverTooOld", contract).compatibility(client: .current) == .serverTooOld)
    #expect(Self.handshake("clientTooOld", contract).compatibility(client: .current) == .clientTooOld)
  }

  @Test(arguments: ["unreachable", "certificateNotTrusted", "nonPulse", "serverUnhealthy", "serverStarting",
                    "somethingNew", "", "Compatible", "server-too-old"])
  func nonVerdictOutcomesAreNil(_ outcome: String) {
    #expect(Self.handshake(outcome, nil).compatibility(client: .current) == nil)
    #expect(Self.handshake(outcome, ContractVersion(major: 1, minor: 0)).compatibility(client: .current) == nil)
  }
}

@Suite struct GroupMirrorCodingTests {
  static let key = GlanceServerKey(UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)
  static let at = Date(timeIntervalSince1970: 1_800_000_000)

  @Test func groupMirrorRoundTrips() throws {
    let server = MirroredServer(
      id: Self.key, nickname: "Home lab", baseURL: URL(string: "https://pulse.example.com")!,
      handshake: MirroredHandshake(outcome: "compatible", contract: ContractVersion(major: 1, minor: 2),
                                   capabilities: [KnownCapability.push], at: Self.at))
    let bare = MirroredServer(id: GlanceServerKey(UUID(uuidString: "00000000-0000-0000-0000-000000000002")!),
                              nickname: "Lab", baseURL: URL(string: "https://lab.example.com")!, handshake: nil)
    let samples = [
      GroupMirror(servers: [server, bare], activeID: Self.key, pushServerID: Self.key,
                  writeHints: [Self.key.description: .unknown(at: Self.at)], publishedAt: Self.at,
                  debugTransport: .init(mockBaseURLs: [URL(string: "http://127.0.0.1:8080")!])),
      GroupMirror(servers: [], activeID: nil, pushServerID: nil, writeHints: [:], publishedAt: Self.at,
                  debugTransport: nil),
    ]
    for mirror in samples {
      #expect(mirror.formatVersion == GroupMirror.formatVersion)
      let data = try JSONEncoder().encode(mirror)
      #expect(try JSONDecoder().decode(GroupMirror.self, from: data) == mirror)
    }
  }

  @Test func followsMirrorRoundTrips() throws {
    let mirror = FollowsMirror(follows: [
      MirroredFollow(server: Self.key, fingerprint: "abc123", activityID: "activity-1", startedAt: Self.at,
                     lastUpdateAt: nil),
      MirroredFollow(server: Self.key, fingerprint: "def456", activityID: "activity-2", startedAt: Self.at,
                     lastUpdateAt: Self.at.addingTimeInterval(30)),
    ])
    #expect(mirror.formatVersion == FollowsMirror.formatVersion)
    let data = try JSONEncoder().encode(mirror)
    #expect(try JSONDecoder().decode(FollowsMirror.self, from: data) == mirror)
  }
}
