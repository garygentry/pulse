import ConnectionStore
import Foundation
import GlanceCore
import MonitoringCore
import PulseKit
import Testing
@testable import Glance

/// Records the form's sends and answers with `outcome`.
@MainActor
final class SubmitRecorder {
  var outcome: WriteOutcome = .unreachable
  var sent: [(write: AlertWrite, key: IdempotencyKey)] = []
  func submit(_ write: AlertWrite, _ key: IdempotencyKey) async -> WriteOutcome {
    sent.append((write, key))
    return outcome
  }
}

@MainActor
final class NowBox {
  var value: Date
  init(_ value: Date) { self.value = value }
}

@MainActor
private struct FormRig {
  let now = NowBox(Date(timeIntervalSince1970: 1_800_000_000))
  let recorder = SubmitRecorder()
  static let labels = ["alertname": "ExampleHostDown", "host": "host-01.example.com", "service": "example-service",
                       "severity": "critical", "zone": "a"]
  let alert: ActiveAlert
  let form: SilenceFormModel

  init(labels: [String: String] = FormRig.labels) {
    let alert = ActiveAlert(ack: nil, annotations: [:], fingerprint: "0000000000000001", group: nil, historyRef: nil,
                            inhibitedBy: [], labels: labels, name: "ExampleHostDown", receivers: [],
                            severity: "critical", silencedBy: [], startsAt: "2026-01-01T00:00:00.000Z",
                            state: .known(.firing), target: nil)
    self.alert = alert
    let now = self.now
    let recorder = self.recorder
    let target = AlertWriteTarget(alert: alert, server: ServerID.make())
    form = SilenceFormModel(alert: alert, target: target, clock: .utc, now: { now.value },
                            submit: { await recorder.submit($0, $1) })
  }
}

@MainActor
struct SilenceFormModelTests {
  @Test(arguments: [(SilenceFormModel.PresetDuration.oneHour, 3600.0), (.fourHours, 14_400.0), (.oneDay, 86_400.0)])
  func presetEndsAtIsNowPlusDurationAtTap(_ preset: SilenceFormModel.PresetDuration, _ seconds: TimeInterval) async {
    let rig = FormRig()
    rig.form.duration = .preset(preset)
    rig.form.rationale = "Planned maintenance window"
    let opened = rig.now.value
    // Time passes while the form is open: the end is taken at the tap.
    rig.now.value = opened.addingTimeInterval(90)
    #expect(rig.form.endsAt == rig.now.value.addingTimeInterval(seconds))
    rig.form.submitTapped()
    _ = await rig.form.lastSubmit?.value
    guard case .silence(_, let endsAt, let rationale)? = rig.recorder.sent.first?.write else {
      Issue.record("expected one silence write, got \(rig.recorder.sent)")
      return
    }
    #expect(endsAt == opened.addingTimeInterval(90 + seconds))
    #expect(rationale == "Planned maintenance window")
  }

  @Test func customRangeUpperBoundIsSevenDaysMinus60s() {
    let rig = FormRig()
    let now = rig.now.value
    #expect(rig.form.customRange.lowerBound == now.addingTimeInterval(60))
    #expect(rig.form.customRange.upperBound == now.addingTimeInterval(7 * 86_400 - 60))
    rig.form.duration = .custom
    rig.form.rationale = "Planned maintenance window"
    rig.form.customEnd = now.addingTimeInterval(30 * 86_400)
    #expect(rig.form.endsAt == now.addingTimeInterval(7 * 86_400 - 60))
    #expect(rig.form.rules.isEmpty)
    rig.form.customEnd = now
    #expect(rig.form.endsAt == now.addingTimeInterval(60))
    rig.form.customEnd = now.addingTimeInterval(7200)
    #expect(rig.form.endsAt == now.addingTimeInterval(7200))
    #expect(rig.form.endsAtText == EstateClock.utc.format(now.addingTimeInterval(7200)))
  }

  @Test func chipsStartFromSilenceScopeDefault() {
    let rig = FormRig()
    let expected = SilenceScope.default(labels: FormRig.labels)
    #expect(rig.form.chips.map(\.matcher) == expected)
    #expect(rig.form.chips.map(\.id) == ["alertname", "host", "service"])
  }

  @Test func alertnameChipNotRemovable() throws {
    let rig = FormRig()
    let alertname = try #require(rig.form.chips.first { $0.id == "alertname" })
    #expect(!alertname.isRemovable)
    let others = rig.form.chips.filter { $0.id != "alertname" }
    #expect(others.allSatisfy { $0.isRemovable })
    rig.form.remove(alertname)
    #expect(rig.form.chips.contains(alertname))
    let host = try #require(rig.form.chips.first { $0.id == "host" })
    rig.form.remove(host)
    #expect(rig.form.chips.map(\.id) == ["alertname", "service"])
  }

  @Test func addAcceptsOnlyAlertLabels() {
    let rig = FormRig()
    #expect(rig.form.addableLabels == [SilenceMatcherInput(name: "severity", value: "critical"),
                                       SilenceMatcherInput(name: "zone", value: "a")])
    rig.form.add(SilenceMatcherInput(name: "severity", value: "warning"))   // wrong value
    rig.form.add(SilenceMatcherInput(name: "team", value: "a"))             // not a label of the alert
    #expect(rig.form.chips.count == 3)
    rig.form.add(SilenceMatcherInput(name: "severity", value: "critical"))
    rig.form.add(SilenceMatcherInput(name: "severity", value: "critical")) // duplicate
    #expect(rig.form.chips.map(\.id) == ["alertname", "host", "service", "severity"])
    #expect(rig.form.chips.last?.isRemovable == true)
    #expect(rig.form.addableLabels == [SilenceMatcherInput(name: "zone", value: "a")])
  }

  @Test func rationaleCounterCountsCodePointsAndPrefixedBytesWithEmoji() {
    let rig = FormRig()
    rig.form.rationale = "  Disk 🔥 swap \n"
    // "Disk 🔥 swap": 11 code points; 10 ASCII bytes + 4 for the emoji, plus "[pulse] " (8).
    #expect(rig.form.rationaleCount.codePoints == 11)
    #expect(rig.form.rationaleCount.bytes == 22)
    rig.form.rationale = "👨‍👩‍👧"
    // One grapheme, five scalars (three emoji, two ZWJs): 4 + 3 + 4 + 3 + 4 bytes.
    #expect(rig.form.rationaleCount.codePoints == 5)
    #expect(rig.form.rationaleCount.bytes == 8 + 18)
    rig.form.rationale = ""
    #expect(rig.form.rationaleCount.codePoints == 0)
    #expect(rig.form.rationaleCount.bytes == 8)
  }

  @Test func submitEnabledIffRulesEmpty() async {
    let rig = FormRig()
    #expect(rig.form.rules.contains(.rationaleTooShort))
    #expect(!rig.form.canSubmit)
    rig.form.submitTapped()
    #expect(rig.form.lastSubmit == nil)
    rig.form.rationale = "Planned maintenance window"
    #expect(rig.form.rules.isEmpty)
    #expect(rig.form.canSubmit)
    // A chip that breaks a bound blocks Submit until removed.
    let rigEmpty = FormRig(labels: ["alertname": "ExampleHostDown", "empty": ""])
    rigEmpty.form.rationale = "Planned maintenance window"
    #expect(rigEmpty.form.rules.contains(.matcherValue))
    #expect(!rigEmpty.form.canSubmit)
    if let chip = rigEmpty.form.chips.first(where: { $0.id == "empty" }) { rigEmpty.form.remove(chip) }
    #expect(rigEmpty.form.rules.isEmpty)
    #expect(rigEmpty.form.canSubmit)
    // Not while a submit is pending.
    rig.form.submitTapped()
    #expect(rig.form.phase == .pending)
    #expect(!rig.form.canSubmit)
    _ = await rig.form.lastSubmit?.value
    #expect(rig.form.canSubmit)
  }

  // MARK: When the reason message appears

  @Test func untouchedReasonHasNoMessageButIsHintedAndBlocksSubmit() {
    let rig = FormRig()
    #expect(rig.form.visibleRules.isEmpty)
    #expect(rig.form.hintedRule == .rationaleTooShort)
    #expect(!rig.form.canSubmit)
    // The text field writes its value back unchanged when it takes focus.
    rig.form.rationale = ""
    #expect(rig.form.visibleRules.isEmpty)
  }

  @Test func editedReasonShowsItsMessageEvenWhenEmptiedAgain() {
    let rig = FormRig()
    rig.form.rationale = "short"
    #expect(rig.form.visibleRules == [.rationaleTooShort])
    #expect(rig.form.hintedRule == nil)
    rig.form.rationale = ""
    #expect(rig.form.visibleRules == [.rationaleTooShort])
    rig.form.rationale = "Planned maintenance window"
    #expect(rig.form.visibleRules.isEmpty)
  }

  @Test func triedSubmitShowsTheMessageAndSendsNothing() {
    let rig = FormRig()
    rig.form.submitTapped()
    #expect(rig.form.visibleRules == [.rationaleTooShort])
    #expect(rig.form.lastSubmit == nil)
  }

  @Test func otherRulesShowAtOnce() {
    let rig = FormRig(labels: ["alertname": "ExampleHostDown", "empty": ""])
    #expect(rig.form.visibleRules == [.matcherValue])
  }

  @Test func identicalResubmitReusesKeyEditedGetsFresh() async throws {
    let rig = FormRig()
    rig.form.rationale = "Planned maintenance window"
    rig.form.submitTapped()
    _ = await rig.form.lastSubmit?.value
    let first = try #require(rig.recorder.sent.first)
    guard case .failed(.unreachable, .resend(first.write, first.key)?) = rig.form.phase else {
      Issue.record("expected a failed phase with the first key, got \(rig.form.phase)")
      return
    }
    // The same form again shortly after: the same request, although the preset's end has moved.
    rig.now.value = rig.now.value.addingTimeInterval(5)
    rig.form.submitTapped()
    _ = await rig.form.lastSubmit?.value
    #expect(rig.recorder.sent[1].key == first.key)
    #expect(rig.recorder.sent[1].write == first.write)
    // Retry reuses the key and write too.
    rig.form.retry()
    _ = await rig.form.lastSubmit?.value
    #expect(rig.recorder.sent[2].key == first.key)
    // An edit gets a fresh key.
    rig.form.rationale = "Planned maintenance window, extended"
    rig.form.submitTapped()
    _ = await rig.form.lastSubmit?.value
    #expect(rig.recorder.sent[3].key != first.key)
    // Past the replay window the operator means a new silence.
    rig.now.value = rig.now.value.addingTimeInterval(SilenceFormModel.replayWindow + 1)
    rig.form.submitTapped()
    _ = await rig.form.lastSubmit?.value
    #expect(rig.recorder.sent[4].key != rig.recorder.sent[3].key)
    // Applied ends the failure.
    rig.recorder.outcome = .applied(nil)
    rig.form.retry()
    _ = await rig.form.lastSubmit?.value
    #expect(rig.form.phase == .result(.appliedRefreshing))
  }

  /// The window counts from the first send, so repeated tapping does not stretch it.
  @Test func replayWindowCountsFromTheFirstSend() async {
    let rig = FormRig()
    rig.form.rationale = "Planned maintenance window"
    for _ in 0..<3 {
      rig.form.submitTapped()
      _ = await rig.form.lastSubmit?.value
      rig.now.value = rig.now.value.addingTimeInterval(40)
    }
    let keys = rig.recorder.sent.map(\.key)
    #expect(keys[1] == keys[0])
    #expect(keys[2] != keys[0])
  }

  @Test func definiteFailureGetsAFreshKeyAndEnd() async throws {
    let rig = FormRig()
    rig.recorder.outcome = .failed(.handler)
    rig.form.rationale = "Planned maintenance window"
    rig.form.submitTapped()
    _ = await rig.form.lastSubmit?.value
    rig.now.value = rig.now.value.addingTimeInterval(5)
    rig.form.submitTapped()
    _ = await rig.form.lastSubmit?.value
    #expect(rig.recorder.sent[1].key != rig.recorder.sent[0].key)
    #expect(rig.recorder.sent[1].write != rig.recorder.sent[0].write)
    rig.form.retry()
    _ = await rig.form.lastSubmit?.value
    #expect(rig.recorder.sent[2].key != rig.recorder.sent[1].key)
    #expect(rig.recorder.sent[2].write == rig.recorder.sent[1].write)
  }
}
