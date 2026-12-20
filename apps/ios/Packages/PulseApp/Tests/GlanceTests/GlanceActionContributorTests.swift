import ConnectionStore
import Foundation
import GlanceCore
import NotificationsCore
import Testing
@preconcurrency import UserNotifications
@testable import Glance

/// The four Glance actions: the lock rule (Acknowledge runs locked, Silence needs authentication and never brings the
/// app forward), the firing-only scope, and offers that follow the push server's write hint.
@Suite struct GlanceActionContributorTests {
  static let both = GlanceActionContributor.Offer(ack: true, silence: true)

  static func actions(_ offer: GlanceActionContributor.Offer = both) -> [UNNotificationAction] {
    GlanceActionContributor.makeActions(offer)
  }

  static var silences: [UNNotificationAction] {
    actions().filter { $0.identifier != GlanceActionID.ack.rawValue }
  }

  // MARK: Lock rule

  @Test func ackOptionsEmpty() throws {
    let ack = try #require(Self.actions().first { $0.identifier == GlanceActionID.ack.rawValue })
    #expect(ack.options == [])
    #expect(!(ack is UNTextInputNotificationAction))
  }

  @Test func eachSilenceIsTextInputWithAuthenticationRequiredOnly() {
    #expect(Self.silences.count == 3)
    for action in Self.silences {
      #expect(action is UNTextInputNotificationAction, "\(action.identifier)")
      #expect(action.options == [.authenticationRequired], "\(action.identifier)")
    }
  }

  @Test func noForegroundOrDestructive() {
    for action in Self.actions() {
      #expect(!action.options.contains(.foreground), "\(action.identifier)")
      #expect(!action.options.contains(.destructive), "\(action.identifier)")
    }
  }

  @Test func placeholderAndButtonCopy() throws {
    for action in Self.silences {
      let input = try #require(action as? UNTextInputNotificationAction)
      #expect(input.textInputPlaceholder == "Reason (10–500 characters)")
      #expect(input.textInputButtonTitle == "Silence")
    }
    #expect(Self.actions().map(\.title) == ["Acknowledge", "Silence 1 h", "Silence 4 h", "Silence 24 h"])
  }

  // MARK: Scope and offers

  @Test func firingCategoryOnly() {
    let contributor = GlanceActionContributor(offer: Self.both)
    for category in NotificationCategoryID.allCases {
      let ids = contributor.actions(for: category).map(\.identifier)
      if category == .alertFiring {
        #expect(ids == GlanceActionID.allCases.map(\.rawValue))
      } else {
        #expect(ids.isEmpty, "\(category)")
      }
    }
  }

  @Test(arguments: [(false, false), (true, false), (false, true), (true, true)])
  func offersNoneAckSilenceBoth(_ ack: Bool, _ silence: Bool) {
    let offer = GlanceActionContributor.offer((server: ServerID.make(),
                                               hint: DeviceWriteHint(ack: ack, silence: silence, denial: nil, at: .now)))
    #expect(offer == GlanceActionContributor.Offer(ack: ack, silence: silence))
    var expected: [GlanceActionID] = []
    if ack { expected.append(.ack) }
    if silence { expected += [.silence1h, .silence4h, .silence24h] }
    let contributor = GlanceActionContributor(offer: offer)
    #expect(contributor.actions(for: .alertFiring).map(\.identifier) == expected.map(\.rawValue))
  }

  @Test func nilHintGivesNone() {
    #expect(GlanceActionContributor.offer(nil) == .none)
    #expect(GlanceActionContributor(offer: .none).actions(for: .alertFiring).isEmpty)
  }

  @Test func updateReturnsFalseForEqualOffer() {
    let contributor = GlanceActionContributor(offer: .none)
    #expect(contributor.update(.none) == false)
    #expect(contributor.update(Self.both) == true)
    #expect(contributor.current == Self.both)
    #expect(contributor.update(Self.both) == false)
    #expect(contributor.actions(for: .alertFiring).count == 4)
    #expect(contributor.update(.none) == true)
    #expect(contributor.actions(for: .alertFiring).isEmpty)
  }

  @Test func actionOrderAckThenSilence1h4h24h() {
    #expect(Self.actions().map(\.identifier) == ["PULSE_ACK", "PULSE_SILENCE_1H", "PULSE_SILENCE_4H",
                                                 "PULSE_SILENCE_24H"])
  }
}
