import SwiftUI
import Testing
@testable import AppShell

@MainActor
private final class CallCounter {
  var count = 0
}

@MainActor
@Suite("Notice center")
struct NoticeCenterTests {
  private func notice(_ id: String, tone: Tone = .info, autoDismiss: Bool = true, message: String = "m",
                      onDismiss: (@MainActor @Sendable () -> Void)? = nil) -> Notice {
    Notice(id: id, tone: tone, title: LocalizedStringResource("test.title", defaultValue: "Title"),
           message: LocalizedStringResource(stringLiteral: message), autoDismiss: autoDismiss, onDismiss: onDismiss)
  }

  @Test("Posting appends and the oldest notice is current")
  func postAppends() {
    let center = NoticeCenter()
    let a = notice("a"), b = notice("b")
    center.post(a)
    center.post(b)
    #expect(center.notices == [a, b])
    #expect(center.current == a)
  }

  @Test("The same id replaces the queued notice in place without calling the old onDismiss")
  func sameIdReplacesInPlace() {
    let center = NoticeCenter()
    let old = CallCounter()
    let a = notice("a", message: "first") { old.count += 1 }
    let b = notice("b")
    let a2 = notice("a", message: "second")
    center.post(a)
    center.post(b)
    center.post(a2)
    #expect(center.notices == [a2, b])
    #expect(center.notices.first?.message == a2.message)
    #expect(old.count == 0)
  }

  @Test("Dismiss calls onDismiss once; a repeat or an unknown id is a no-op")
  func dismissCallsOnce() {
    let center = NoticeCenter()
    let calls = CallCounter()
    center.post(notice("a") { calls.count += 1 })
    center.dismiss(id: "a")
    #expect(calls.count == 1)
    #expect(center.notices.isEmpty)
    center.dismiss(id: "a")
    center.dismiss(id: "unknown")
    #expect(calls.count == 1)
  }

  @Test("onDismiss may post a new notice")
  func dismissedCanPostAgain() {
    let center = NoticeCenter()
    let next = notice("next")
    center.post(notice("a") { [center] in center.post(next) })
    center.dismiss(id: "a")
    #expect(center.notices == [next])
  }

  @Test("Warn and danger never auto-dismiss; info keeps its choice")
  func persistentTonesNeverAutoDismiss() {
    #expect(notice("w", tone: .warn, autoDismiss: true).autoDismiss == false)
    #expect(notice("d", tone: .danger, autoDismiss: true).autoDismiss == false)
    #expect(notice("i", tone: .info, autoDismiss: true).autoDismiss == true)
    #expect(notice("i", tone: .info, autoDismiss: false).autoDismiss == false)
  }

  @Test("Equality ignores onDismiss")
  func equalityIgnoresClosure() {
    let a = notice("a") {}
    let b = notice("a")
    #expect(a == b)
    #expect(notice("a") != notice("b"))
    #expect(notice("a", tone: .info) != notice("a", tone: .ok))
  }

  @Test("Over capacity the oldest auto-dismiss notice goes first, then the oldest; the new one stays")
  func capacityEviction() {
    let center = NoticeCenter()
    let evicted = CallCounter()
    // Fill: one persistent first, then auto-dismiss notices.
    center.post(notice("p0", tone: .warn) { evicted.count += 1 })
    for i in 1..<NoticeCenter.capacity {
      center.post(notice("a\(i)") { evicted.count += 1 })
    }
    #expect(center.notices.count == NoticeCenter.capacity)
    center.post(notice("new1", tone: .danger))
    #expect(center.notices.count == NoticeCenter.capacity)
    #expect(!center.notices.contains { $0.id == "a1" })
    #expect(center.notices.first?.id == "p0")
    #expect(center.notices.last?.id == "new1")

    // With only persistent notices queued, the oldest goes; the new one is kept even if it auto-dismisses.
    let persistent = NoticeCenter()
    for i in 0..<NoticeCenter.capacity {
      persistent.post(notice("w\(i)", tone: .warn) { evicted.count += 1 })
    }
    persistent.post(notice("fresh", tone: .info, autoDismiss: true))
    #expect(persistent.notices.count == NoticeCenter.capacity)
    #expect(persistent.notices.first?.id == "w1")
    #expect(persistent.notices.last?.id == "fresh")
    #expect(evicted.count == 0)
  }

  @Test("Auto-dismiss delay: info gets it, nil with assistive technology or a persistent tone")
  func autoDismissDelay() {
    let info = notice("i")
    #expect(NoticeCenter.autoDismissDelay(for: info, assistiveTechnologyRunning: false) == .seconds(6))
    #expect(NoticeCenter.autoDismissDelay(for: info, assistiveTechnologyRunning: false)
            == NoticeCenter.autoDismissDelay)
    #expect(NoticeCenter.autoDismissDelay(for: info, assistiveTechnologyRunning: true) == nil)
    #expect(NoticeCenter.autoDismissDelay(for: notice("w", tone: .warn), assistiveTechnologyRunning: false) == nil)
    #expect(NoticeCenter.autoDismissDelay(for: notice("n", autoDismiss: false), assistiveTechnologyRunning: false)
            == nil)
  }

  @Test("Six distinct banner symbols, one per tone")
  func bannerSymbols() {
    let symbols = Tone.allCases.map(NoticeBanner.symbol(for:))
    #expect(symbols.count == 6)
    #expect(Set(symbols).count == 6)
    #expect(NoticeBanner.symbol(for: .ok) == LucideIcon.circleCheck.sfSymbol)
    #expect(NoticeBanner.symbol(for: .warn) == LucideIcon.triangleAlert.sfSymbol)
    #expect(NoticeBanner.symbol(for: .danger) == LucideIcon.octagonAlert.sfSymbol)
    #expect(NoticeBanner.symbol(for: .info) == LucideIcon.info.sfSymbol)
    #expect(NoticeBanner.symbol(for: .pending) == LucideIcon.clock.sfSymbol)
    #expect(NoticeBanner.symbol(for: .neutral) == LucideIcon.circleAlert.sfSymbol)
  }

  @Test("Banner text is bounded only at accessibility sizes, to a quarter of the window")
  func bannerTextCap() {
    #expect(NoticeBanner.textHeightCap(windowHeight: 874, isAccessibilitySize: true) == 218)
    #expect(NoticeBanner.textHeightCap(windowHeight: 874, isAccessibilitySize: false) == nil)
    #expect(NoticeBanner.textHeightCap(windowHeight: nil, isAccessibilitySize: true) == nil)
    #expect(NoticeBanner.textHeightCap(windowHeight: 0, isAccessibilitySize: true) == nil)
  }
}
