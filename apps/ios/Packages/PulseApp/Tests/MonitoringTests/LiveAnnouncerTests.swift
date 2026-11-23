import AppShell
import Foundation
import MonitoringCore
import PulseKit
import Testing
@testable import Monitoring

/// Records every posted announcement as plain text.
@MainActor
private final class PostRecorder {
  var posted: [String] = []

  func announcer(onScreen: Bool = true) -> LiveAnnouncer {
    let announcer = LiveAnnouncer(section: .overview) { [weak self] text in
      self?.posted.append(String(text.characters))
    }
    announcer.isOnScreen = onScreen
    return announcer
  }
}

private typealias Observation = LiveAnnouncer.Observation

@MainActor
@Suite("LiveAnnouncer")
struct LiveAnnouncerTests {
  private func obs(_ count: Int?, _ worst: LiveAnnouncer.Worst?) -> Observation {
    Observation(firingCount: count, worst: worst)
  }

  @Test("The first observation is the baseline and posts nothing")
  func baselinePostsNothing() {
    let recorder = PostRecorder()
    let announcer = recorder.announcer()
    announcer.observe(obs(5, .target(.critical)))
    #expect(recorder.posted.isEmpty)
  }

  @Test("A rise in the firing count uses the plural forms")
  func newFiringPlural() {
    let recorder = PostRecorder()
    let announcer = recorder.announcer()
    announcer.observe(obs(1, .target(.ok)))
    announcer.observe(obs(3, .target(.ok)))
    announcer.observe(obs(4, .target(.ok)))
    #expect(recorder.posted == ["2 new firing alerts", "1 new firing alert"])
  }

  @Test("A fall in the firing count says fewer")
  func fewerFiring() {
    let recorder = PostRecorder()
    let announcer = recorder.announcer()
    announcer.observe(obs(5, nil))
    announcer.observe(obs(2, nil))
    announcer.observe(obs(1, nil))
    #expect(recorder.posted == ["3 fewer firing alerts", "1 fewer firing alert"])
  }

  @Test("A worst-status change posts once, with the status-table label")
  func worstChangePostsOnce() {
    let recorder = PostRecorder()
    let announcer = recorder.announcer()
    announcer.observe(obs(2, .target(.warning)))
    announcer.observe(obs(2, .target(.critical)))
    announcer.observe(obs(2, .target(.critical)))
    #expect(recorder.posted == ["Worst status now Critical"])

    let alerts = PostRecorder()
    let alertsAnnouncer = alerts.announcer()
    alertsAnnouncer.observe(obs(2, .severity(.critical)))
    alertsAnnouncer.observe(obs(2, .severity(.warning)))
    #expect(alerts.posted == ["Worst firing severity now Warning"])
  }

  @Test("When both change, the firing count is announced first")
  func bothFiringFirst() {
    let diff = LiveAnnouncer.diff(obs(1, .severity(.warning)), obs(2, .severity(.critical)))
    #expect(diff == [.newFiring(1), .worstChanged(.severity(.critical))])

    let recorder = PostRecorder()
    let announcer = recorder.announcer()
    announcer.observe(obs(1, .target(.warning)))
    announcer.observe(obs(2, .target(.critical)))
    #expect(recorder.posted == ["1 new firing alert", "Worst status now Critical"])
  }

  @Test("Equal observations announce nothing")
  func noneWhenEqual() {
    #expect(LiveAnnouncer.diff(obs(3, .target(.ok)), obs(3, .target(.ok))).isEmpty)
    #expect(LiveAnnouncer.diff(obs(0, .severity(nil)), obs(0, .severity(nil))).isEmpty)
    let recorder = PostRecorder()
    let announcer = recorder.announcer()
    announcer.observe(obs(3, .target(.ok)))
    announcer.observe(obs(3, .target(.ok)))
    #expect(recorder.posted.isEmpty)
  }

  @Test("A nil on either side of a field is no change")
  func nilIsNoChange() {
    #expect(LiveAnnouncer.diff(obs(nil, nil), obs(4, .target(.critical))).isEmpty)
    #expect(LiveAnnouncer.diff(obs(4, .target(.critical)), obs(nil, nil)).isEmpty)
    #expect(LiveAnnouncer.diff(obs(nil, .target(.ok)), obs(2, .target(.ok))).isEmpty)
    #expect(LiveAnnouncer.diff(obs(2, nil), obs(5, .target(.ok))) == [.newFiring(3)])
    // Nothing firing any more is left to the count announcement.
    #expect(LiveAnnouncer.diff(obs(1, .severity(.critical)), obs(0, .severity(nil))) == [.fewerFiring(1)])
  }

  @Test("Off-screen observations post nothing and move the baseline")
  func offScreenPostsNothing() {
    let recorder = PostRecorder()
    let announcer = recorder.announcer(onScreen: false)
    announcer.observe(obs(1, .target(.ok)))
    announcer.observe(obs(4, .target(.critical)))
    #expect(recorder.posted.isEmpty)

    // Back on screen: the difference that happened while away is not announced.
    announcer.isOnScreen = true
    announcer.observe(obs(4, .target(.critical)))
    #expect(recorder.posted.isEmpty)
    announcer.observe(obs(5, .target(.critical)))
    #expect(recorder.posted == ["1 new firing alert"])
  }

  @Test("diff is pure: same inputs, same output, nothing posted")
  func diffIsPure() {
    let recorder = PostRecorder()
    let announcer = recorder.announcer()
    announcer.observe(obs(1, .target(.ok)))
    let old = obs(1, .target(.ok))
    let new = obs(3, .target(.warning))
    let first = LiveAnnouncer.diff(old, new)
    let second = LiveAnnouncer.diff(old, new)
    #expect(first == second)
    #expect(first == [.newFiring(2), .worstChanged(.target(.warning))])
    #expect(recorder.posted.isEmpty)
  }

  @Test("Text uses status-table labels and holds no names")
  func textUsesStatusLabels() {
    let unknown = String(localized: LiveAnnouncer.text(.worstChanged(.severity(.unknown))))
    #expect(unknown == "Worst firing severity now Unknown")
    let suppressed = String(localized: LiveAnnouncer.text(.worstChanged(.target(.suppressed))))
    #expect(suppressed == "Worst status now Suppressed")
  }
}
