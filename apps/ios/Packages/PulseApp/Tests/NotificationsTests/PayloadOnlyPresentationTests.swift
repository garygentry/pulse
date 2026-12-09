import AppShell
import Foundation
import NotificationsCore
import PulseKit
import Testing
@testable import Notifications

@Suite("PayloadOnlyPresentation")
struct PayloadOnlyPresentationTests {
  static let labels: [PayloadOnlyLabel] = [.serverUnreachable, .serverNoLongerConnected]
  static let statuses: [PushAlertStatus] = [.firing, .resolved]

  @Test func unreachableIsWarn() {
    let p = PayloadOnlyPresentation.label(.serverUnreachable)
    #expect(p.tone == .warn)
    #expect(p.symbol == "wifi.exclamationmark")
    #expect(p.label.key == NotificationsStrings.payloadLabelUnreachable.key)
    #expect(PayloadOnlyPresentation.identifier(.serverUnreachable) == "payloadOnly.label.unreachable")
  }

  @Test func noLongerConnectedIsNeutral() {
    let p = PayloadOnlyPresentation.label(.serverNoLongerConnected)
    #expect(p.tone == .neutral)
    #expect(p.symbol == "bell.slash")
    #expect(p.label.key == NotificationsStrings.payloadLabelNoLongerConnected.key)
    #expect(PayloadOnlyPresentation.identifier(.serverNoLongerConnected) == "payloadOnly.label.noLongerConnected")
  }

  @Test func firingIsWarnBell() {
    let p = PayloadOnlyPresentation.status(.firing)
    #expect(p.tone == .warn)
    #expect(p.symbol == "bell")
    #expect(p.label.key == NotificationsStrings.payloadFiring.key)
  }

  @Test func resolvedIsOkCheckmark() {
    let p = PayloadOnlyPresentation.status(.resolved)
    #expect(p.tone == .ok)
    #expect(p.symbol == "checkmark.circle")
    #expect(p.label.key == NotificationsStrings.payloadResolved.key)
  }

  @Test func symbolsNonEmpty() {
    let all = Self.labels.map(PayloadOnlyPresentation.label) + Self.statuses.map(PayloadOnlyPresentation.status)
    #expect(all.count == 4)
    for p in all {
      #expect(!p.symbol.isEmpty)
      #expect(p.tone != .danger)
    }
  }

  @Test func identifiersDistinct() {
    let ids = Self.labels.map(PayloadOnlyPresentation.identifier)
    #expect(Set(ids).count == Self.labels.count)
    #expect(ids.allSatisfy { $0.hasPrefix("payloadOnly.label.") })
  }
}
