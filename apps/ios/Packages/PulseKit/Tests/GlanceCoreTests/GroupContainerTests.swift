import Foundation
import Testing
@testable import GlanceCore

@Suite struct GroupContainerTests {
  static let group = "group.com.example.pulse"
  static let entitlementURL = URL(filePath: "/tmp/entitlement-container", directoryHint: .isDirectory)

  @Test func entitlementWins() {
    var env: [String: String] = [:]
    #if DEBUG
    env[GroupContainer.simulatorPathEnvironmentKey] = "/tmp/env-container"
    env[GroupContainer.simulatorSharedResourcesKey] = "/tmp/shared"
    #endif
    let resolution = GroupContainer.resolve(
      groupIdentifier: Self.group, containerURL: { _ in Self.entitlementURL }, environment: env)
    #expect(resolution == .entitlement(Self.entitlementURL))
    #expect(resolution?.kind == "entitlement")
    #expect(resolution?.url == Self.entitlementURL)
  }

  @Test func containerLookupReceivesTheGroupIdentifier() {
    var seen: [String] = []
    _ = GroupContainer.resolve(groupIdentifier: Self.group, containerURL: { seen.append($0); return nil },
                               environment: [:])
    #expect(seen == [Self.group])
  }

  @Test func nilGroupIdentifierIsNil() {
    let resolution = GroupContainer.resolve(
      groupIdentifier: nil, containerURL: { _ in Self.entitlementURL }, environment: [:])
    #expect(resolution == nil)
  }

  @Test func noRuleIsNil() {
    #expect(GroupContainer.resolve(groupIdentifier: Self.group, containerURL: { _ in nil }, environment: [:]) == nil)
  }

  #if DEBUG
  @Test func debugEnvironmentPath() {
    let env = [GroupContainer.simulatorPathEnvironmentKey: "/tmp/env-container",
               GroupContainer.simulatorSharedResourcesKey: "/tmp/shared"]
    let resolution = GroupContainer.resolve(groupIdentifier: Self.group, containerURL: { _ in nil }, environment: env)
    #expect(resolution == .debugEnvironment(URL(filePath: "/tmp/env-container", directoryHint: .isDirectory)))
    #expect(resolution?.kind == "debugEnvironment")
  }

  @Test func debugSimulatorSharedPath() {
    let env = [GroupContainer.simulatorSharedResourcesKey: "/tmp/shared"]
    let resolution = GroupContainer.resolve(groupIdentifier: Self.group, containerURL: { _ in nil }, environment: env)
    #expect(resolution?.kind == "debugSimulatorShared")
    #expect(resolution?.url.path(percentEncoded: false) == "/tmp/shared/PulseAppGroup/\(Self.group)/")
  }

  @Test(arguments: ["relative/path", "./here", "/tmp/../etc", "/tmp/a/..", "", ".."])
  func unsafeEnvironmentPathRefused(_ path: String) {
    let env = [GroupContainer.simulatorPathEnvironmentKey: path]
    #expect(GroupContainer.resolve(groupIdentifier: Self.group, containerURL: { _ in nil }, environment: env) == nil)
    // A refused environment path falls through to the simulator-shared rule.
    let withShared = env.merging([GroupContainer.simulatorSharedResourcesKey: "/tmp/shared"]) { a, _ in a }
    let resolution = GroupContainer.resolve(groupIdentifier: Self.group, containerURL: { _ in nil },
                                            environment: withShared)
    #expect(resolution?.kind == "debugSimulatorShared")
  }

  @Test func relativeSharedResourcesRefused() {
    let env = [GroupContainer.simulatorSharedResourcesKey: "shared"]
    #expect(GroupContainer.resolve(groupIdentifier: Self.group, containerURL: { _ in nil }, environment: env) == nil)
  }

  @Test func debugKeyNames() {
    #expect(GroupContainer.simulatorPathEnvironmentKey == "PULSE_SIM_GROUP_PATH")
    #expect(GroupContainer.simulatorSharedResourcesKey == "SIMULATOR_SHARED_RESOURCES_DIRECTORY")
  }
  #endif

  @Test func infoPlistKey() {
    #expect(GroupContainer.infoPlistKey == "PulseAppGroup")
  }

  @Test func groupIdentifierFromInfoValue() {
    #expect(GroupContainer.groupIdentifier(infoValue: Self.group) == Self.group)
    #expect(GroupContainer.groupIdentifier(infoValue: nil) == nil)
    #expect(GroupContainer.groupIdentifier(infoValue: "") == nil)
    #expect(GroupContainer.groupIdentifier(infoValue: "   ") == nil)
    #expect(GroupContainer.groupIdentifier(infoValue: 42) == nil)
  }

  @Test func unexpandedBuildSettingIsNil() {
    #expect(GroupContainer.groupIdentifier(infoValue: "$(PULSE_APP_GROUP)") == nil)
  }

  @Test func bundleWithoutTheKeyIsNil() {
    // The test runner's bundle carries no PulseAppGroup key.
    #expect(GroupContainer.groupIdentifier(bundle: Bundle(for: BundleToken.self)) == nil)
  }
}

private final class BundleToken {}
