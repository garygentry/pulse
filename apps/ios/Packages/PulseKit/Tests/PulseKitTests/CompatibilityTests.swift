import Foundation
import Testing
@testable import PulseKit

@Suite("Handshake compatibility decision")
struct CompatibilityTests {
  static func session(_ contract: SessionContract?) -> SessionPayload {
    SessionPayload(authMode: .known(AuthMode.none), capabilities: SessionCapabilities(ack: false, proposeEstateEdit: false, silence: false),
                   contract: contract, identity: nil)
  }
  static func contract(_ major: Int, _ minor: Int, _ capabilities: [String] = []) -> SessionContract {
    SessionContract(major: major, minor: minor, capabilities: capabilities)
  }
  static let client = ContractRequirement(major: 1, minMinor: 2)

  @Test("Row 1: no contract member → serverTooOld")
  func row1Absent() {
    #expect(Compatibility.decide(client: Self.client, session: Self.session(nil)) == .serverTooOld)
  }

  @Test("Row 2: server major above the client's → clientTooOld")
  func row2NewerMajor() {
    #expect(Compatibility.decide(client: Self.client, session: Self.session(Self.contract(2, 0))) == .clientTooOld)
    // Row 2 wins even when the minor would also be too low.
    #expect(Compatibility.decide(client: Self.client, session: Self.session(Self.contract(2, 9))) == .clientTooOld)
  }

  @Test("Row 3: server major below the client's → serverTooOld")
  func row3OlderMajor() {
    #expect(Compatibility.decide(client: Self.client, session: Self.session(Self.contract(0, 99))) == .serverTooOld)
  }

  @Test("Row 4: same major, minor below minMinor → serverTooOld")
  func row4OlderMinor() {
    #expect(Compatibility.decide(client: Self.client, session: Self.session(Self.contract(1, 1))) == .serverTooOld)
  }

  @Test("Row 5: same major, minor at or above minMinor → compatible", arguments: [2, 3, 40])
  func row5Compatible(minor: Int) {
    #expect(Compatibility.decide(client: Self.client, session: Self.session(Self.contract(1, minor))) == .compatible)
  }

  @Test("The current requirement is 1.0 and accepts any 1.x server")
  func currentRequirement() {
    #expect(ContractRequirement.current == ContractRequirement(major: 1, minMinor: 0))
    #expect(ContractRequirement.current.headerValue == "1.0")
    #expect(Compatibility.decide(client: .current, session: Self.session(Self.contract(1, 0))) == .compatible)
  }

  @Test("Fixture names match the contract outcome strings")
  func fixtureNames() {
    #expect(Compatibility.compatible.fixtureName == "compatible")
    #expect(Compatibility.serverTooOld.fixtureName == "server-too-old")
    #expect(Compatibility.clientTooOld.fixtureName == "client-too-old")
  }

  @Test("The side to update follows the outcome")
  func sideToUpdate() {
    #expect(Compatibility.compatible.sideToUpdate == nil)
    #expect(Compatibility.serverTooOld.sideToUpdate == .updateServer)
    #expect(Compatibility.clientTooOld.sideToUpdate == .updateApp)
  }

  @Test("Version and unknown capability names are kept as reported")
  func versionAndCapabilities() {
    let c = Self.contract(1, 4, ["push", "something-new"])
    #expect(c.version == ContractVersion(major: 1, minor: 4))
    #expect(c.version.description == "1.4")
    #expect(c.capabilities == ["push", "something-new"])
  }

  @Test("The client announcement is ios on the contract headers")
  func announcement() {
    #expect(ClientAnnouncement.clientName == "ios")
    #expect(ClientAnnouncement.clientHeader.lowercased() == "x-pulse-client")
    #expect(ClientAnnouncement.contractHeader.lowercased() == "x-pulse-contract")
    #expect(ClientAnnouncement.clientName.wholeMatch(of: /[a-z0-9-]{1,32}/) != nil)
  }
}
