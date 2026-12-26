import ConnectionStore
import Foundation
import GlanceCore
import MonitoringCore
import PulseKit
import SwiftUI
import Testing
@testable import Glance

@MainActor
@Suite("GlanceDetailAccessory")
struct GlanceDetailAccessoryTests {
  private func accessory(_ rig: CoordinatorRig) -> GlanceDetailAccessory {
    GlanceDetailAccessory(coordinator: rig.coordinator, credentials: rig.credentials, clock: { .utc })
  }

  @Test func footnoteIffServerIsNotPushServer() {
    let rig = CoordinatorRig()
    let sut = accessory(rig)
    let alert = WriteFixtures.alert()
    #expect(sut.footnote(for: alert, server: rig.push) == nil)
    let note = sut.footnote(for: alert, server: rig.other)
    #expect(note?.key == "detail.write.notPushServerFootnote")
  }

  @Test func footnoteWhenPushOff() {
    let rig = CoordinatorRig()
    rig.credentials.pushServer = nil
    let sut = accessory(rig)
    #expect(sut.footnote(for: WriteFixtures.alert(), server: rig.push)?.key == "detail.write.notPushServerFootnote")
    #expect(sut.footnote(for: WriteFixtures.alert(), server: rig.other) != nil)
  }

  @Test func silenceAccessoryEmptyWithoutSilenceAvailability() {
    let rig = CoordinatorRig()
    let sut = accessory(rig)
    let alert = WriteFixtures.alert(silencedBy: ["s1"])
    #expect(sut.offersExpire(alert: alert, server: rig.push))
    // A hint without silence: no Expire button.
    rig.hints.hints[rig.push] = DeviceWriteHint(ack: true, silence: false, denial: .server(.known(.capabilityFalse)),
                                                at: rig.wall.now)
    #expect(!sut.offersExpire(alert: alert, server: rig.push))
    // Never on another server.
    #expect(!sut.offersExpire(alert: alert, server: rig.other))
    // Rendering the empty and the button forms both evaluate without trapping.
    _ = ImageRenderer(content: sut.silenceAccessory(for: WriteFixtures.silence("s1"), alert: alert, server: rig.push))
      .cgImage
  }

  @Test func nonPushServerRendersNoControls() {
    let rig = CoordinatorRig()
    let sut = accessory(rig)
    #expect(sut.showsControls(on: rig.push))
    #expect(!sut.showsControls(on: rig.other))
    rig.credentials.pushServer = nil
    #expect(!sut.showsControls(on: rig.push))
    _ = ImageRenderer(content: sut.accessory(for: WriteFixtures.alert(), server: rig.other)).cgImage
  }

  @Test func modelCachedPerFingerprintAcrossCalls() {
    let rig = CoordinatorRig()
    let sut = accessory(rig)
    let first = sut.model(for: WriteFixtures.alert(), server: rig.push)
    _ = sut.accessory(for: WriteFixtures.alert(), server: rig.push)
    let again = sut.model(for: WriteFixtures.alert(), server: rig.push)
    #expect(first === again)
    let otherAlert = sut.model(for: WriteFixtures.alert("0000000000000002"), server: rig.push)
    #expect(otherAlert !== first)
    #expect(otherAlert.target.fingerprint == "0000000000000002")
    #expect(sut.models.count == 2)
  }

  /// The sheet host presents what the controls open, so both must hold the same model.
  @Test func sheetHostSharesTheControlsModel() {
    let rig = CoordinatorRig()
    let sut = accessory(rig)
    _ = sut.accessory(for: WriteFixtures.alert(), server: rig.push)
    let model = sut.model(for: WriteFixtures.alert(), server: rig.push)
    let host = sut.sheetHost(for: WriteFixtures.alert(), server: rig.push)
    #expect(String(describing: host).contains("WriteSheetHost"))
    #expect(sut.models.count == 1)
    #expect(sut.model(for: WriteFixtures.alert(), server: rig.push) === model)
  }

  @Test func cacheClearedWhenServerStopsBeingActive() {
    let rig = CoordinatorRig()
    let sut = accessory(rig)
    let onPush = sut.model(for: WriteFixtures.alert(), server: rig.push)
    _ = sut.model(for: WriteFixtures.alert(), server: rig.other)
    #expect(sut.models.keys.allSatisfy { $0.server == rig.other })
    let back = sut.model(for: WriteFixtures.alert(), server: rig.push)
    #expect(back !== onPush)
  }

  /// A write that fails after the operator switched servers is still reported when they come back.
  @Test func pendingAndFailedModelsSurviveAServerSwitch() async {
    let rig = CoordinatorRig()
    rig.client.behavior = .after(.seconds(1), rig.clock, .unreachable(.offline))
    let sut = accessory(rig)
    let model = sut.model(for: WriteFixtures.alert(), server: rig.push)
    model.acknowledge()
    #expect(await rig.clock.waitPatientlyForSleepers(2))
    _ = sut.model(for: WriteFixtures.alert(), server: rig.other)
    await rig.clock.advance(by: .seconds(1))
    _ = await model.lastSubmit?.value
    _ = sut.model(for: WriteFixtures.alert(), server: rig.other)
    let back = sut.model(for: WriteFixtures.alert(), server: rig.push)
    #expect(back === model)
    guard case .failed(.unreachable, _)? = back.phases[.ack] else {
      Issue.record("the failure was lost")
      return
    }
    // Once dismissed there is nothing left to keep.
    back.dismissFailure(.ack)
    _ = sut.model(for: WriteFixtures.alert(), server: rig.other)
    #expect(sut.models.count == 1)
  }
}
