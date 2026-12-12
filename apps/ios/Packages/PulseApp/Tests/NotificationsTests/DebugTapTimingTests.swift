#if DEBUG
import Foundation
import Testing
@testable import Notifications

/// The Debug-only tap timer: a destination counts only after a tap, the first one wins, and alert detail's
/// Foundation notification is observed.
@Suite("Debug tap timing", .serialized)
struct DebugTapTimingTests {
  static let sheetKind = "payloadOnly.label.unreachable"

  @Test func destinationBeforeTapIsIgnored() {
    DebugTapTiming.reset()
    DebugTapTiming.recordDestination(Self.sheetKind)
    #expect(DebugTapTiming.summary.isEmpty)
  }

  @Test func firstDestinationAfterTapWins() {
    DebugTapTiming.reset()
    DebugTapTiming.recordDidReceive()
    DebugTapTiming.recordDestination(Self.sheetKind)
    DebugTapTiming.recordDestination(DebugTapTiming.alertDetailKind)
    let parts = DebugTapTiming.summary.split(separator: " ")
    #expect(parts.count == 2)
    #expect(parts.first.map(String.init) == Self.sheetKind)
    #expect(Int(parts.last ?? "") != nil)
  }

  @Test func newTapRestartsTheMeasurement() {
    DebugTapTiming.reset()
    DebugTapTiming.recordDidReceive()
    DebugTapTiming.recordDestination(Self.sheetKind)
    DebugTapTiming.recordDidReceive()
    #expect(DebugTapTiming.summary.isEmpty)
  }

  @Test func marksFollowTheSpan() {
    DebugTapTiming.reset()
    DebugTapTiming.recordDidReceive()
    DebugTapTiming.mark("received")
    DebugTapTiming.mark("received")
    DebugTapTiming.recordDestination(Self.sheetKind)
    DebugTapTiming.mark("late")
    let parts = DebugTapTiming.summary.split(separator: " ")
    #expect(parts.count == 3)
    #expect(parts.last?.hasPrefix("received=") == true)
  }

  @Test func alertDetailNotificationRecordsAlertDetail() {
    DebugTapTiming.reset()
    DebugTapTiming.recordDidReceive()
    NotificationCenter.default.post(name: Notification.Name("pulse.debug.alertDetailShown"), object: nil)
    #expect(DebugTapTiming.summary.hasPrefix("alertDetail "))
  }
}
#endif
