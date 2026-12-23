import Foundation
import GlanceCore
import MonitoringCore
import Observation
import PulseKit

/// The silence form for one alert: duration, matcher chips and reason, validated as the server will.
///
/// The `endsAt` sent is computed at the tap. Resubmitting the exact write that just failed reuses its key (the same
/// action retried); any edit mints a fresh key.
///
/// Concurrency: `@MainActor @Observable`.
@MainActor @Observable
public final class SilenceFormModel: Identifiable {
  /// The duration choice.
  public enum Duration: Hashable, Sendable {
    /// One of the presets.
    case preset(PresetDuration)
    /// A custom end, `customEnd`.
    case custom
  }

  /// The preset durations.
  public enum PresetDuration: CaseIterable, Hashable, Sendable {
    case oneHour, fourHours, oneDay

    /// 1 h, 4 h or 24 h.
    public var duration: Swift.Duration {
      switch self {
      case .oneHour: .seconds(3600)
      case .fourHours: .seconds(4 * 3600)
      case .oneDay: .seconds(24 * 3600)
      }
    }
  }

  /// One matcher chip.
  public struct Chip: Hashable, Identifiable, Sendable {
    /// The matcher, `name = value`.
    public let matcher: SilenceMatcherInput
    /// The label name.
    public var id: String { matcher.name }
    /// The alertname chip cannot be removed.
    public let isRemovable: Bool
  }

  /// A form instance (sheet identity).
  public let id = UUID()
  /// The alert and server the silence is for.
  public let target: AlertWriteTarget
  /// The duration choice.
  public var duration: Duration = .preset(.oneHour)
  /// The custom end; clamped to `customRange` when used.
  public var customEnd: Date
  /// The matcher chips, starting from the default scope.
  public private(set) var chips: [Chip]
  /// The reason being typed.
  public var rationale: String = "" {
    // A text field can write its unchanged value back when it takes focus: that is not an edit.
    didSet { if rationale != oldValue { showsReasonRules = true } }
  }
  /// The reason was edited or a submit was tried, so its failing rules are shown.
  private var showsReasonRules = false
  /// The form's write state.
  public private(set) var phase: AlertWriteControlsModel.Phase = .idle

  @ObservationIgnored private let labels: [String: String]
  @ObservationIgnored private let clock: EstateClock
  @ObservationIgnored private let now: @MainActor () -> Date
  @ObservationIgnored private let submit: @MainActor (AlertWrite, IdempotencyKey) async -> WriteOutcome
  /// The last write sent and its key.
  @ObservationIgnored private var last: (write: AlertWrite, key: IdempotencyKey)?
  /// The newest send. Tests await it.
  @ObservationIgnored private(set) var lastSubmit: Task<WriteOutcome, Never>?

  /// A form for `alert`. Chips come from `SilenceScope.default(labels:)`; the alertname chip is not removable.
  init(alert: ActiveAlert, target: AlertWriteTarget, clock: EstateClock, now: @escaping @MainActor () -> Date,
       submit: @escaping @MainActor (AlertWrite, IdempotencyKey) async -> WriteOutcome) {
    self.target = target
    self.labels = alert.labels
    self.clock = clock
    self.now = now
    self.submit = submit
    self.customEnd = now().addingTimeInterval(Self.seconds(PresetDuration.oneHour.duration))
    self.chips = (SilenceScope.default(labels: alert.labels) ?? []).map {
      Chip(matcher: $0, isRemovable: $0.name != Self.alertnameLabel)
    }
  }

  /// `now + 1 min … now + 7 d − 60 s`, so latency and small skew never cross the server's 7-day bound.
  public var customRange: ClosedRange<Date> {
    let base = now()
    let upper = base.addingTimeInterval(Self.seconds(MutationLimits.silenceMaxDuration) - 60)
    return base.addingTimeInterval(60)...upper
  }

  /// The end time if submitted now.
  public var endsAt: Date {
    switch duration {
    case .preset(let preset):
      return now().addingTimeInterval(Self.seconds(preset.duration))
    case .custom:
      let range = customRange
      return min(max(customEnd, range.lowerBound), range.upperBound)
    }
  }

  /// `endsAt` in the estate's time zone.
  public var endsAtText: String { clock.format(endsAt) }

  /// Labels not yet chips, ascending by name. Values that break bounds are listed; adding one shows its rule.
  public var addableLabels: [SilenceMatcherInput] {
    let used = Set(chips.map(\.id))
    return labels.filter { !used.contains($0.key) }
      .map { SilenceMatcherInput(name: $0.key, value: $0.value) }
      .sorted { $0.name.utf16.lexicographicallyPrecedes($1.name.utf16) }
  }

  /// Add a chip for one of the alert's own labels, with its exact value. Duplicates and foreign labels are ignored.
  public func add(_ matcher: SilenceMatcherInput) {
    guard let value = labels[matcher.name], value.unicodeScalars.elementsEqual(matcher.value.unicodeScalars),
          !chips.contains(where: { $0.id == matcher.name }) else { return }
    chips.append(Chip(matcher: matcher, isRemovable: matcher.name != Self.alertnameLabel))
  }

  /// Remove a chip; a no-op for the alertname chip.
  public func remove(_ chip: Chip) {
    guard chip.isRemovable else { return }
    chips.removeAll { $0.id == chip.id }
  }

  /// Trimmed code points, and the UTF-8 bytes of `"[pulse] " + trimmed` as the server stores it.
  public var rationaleCount: (codePoints: Int, bytes: Int) {
    let trimmed = MutationValidator.trimmed(rationale)
    return (trimmed.unicodeScalars.count, (MutationLimits.silenceCommentPrefix + trimmed).utf8.count)
  }

  /// Every failing rule for the current values at `now()`.
  public var rules: [MutationValidator.Rule] {
    MutationValidator.validate(write(endsAt: endsAt), fingerprint: target.fingerprint, alertName: target.alertName,
                               now: now())
  }

  /// The failing rules to show as messages. A reason nobody has typed yet is not reported as wrong.
  public var visibleRules: [MutationValidator.Rule] {
    showsReasonRules ? rules : rules.filter { !Self.reasonRules.contains($0) }
  }

  /// A failing reason rule that has no message yet: VoiceOver reads it as a hint, so the rule can still be learned.
  public var hintedRule: MutationValidator.Rule? {
    showsReasonRules ? nil : rules.first(where: Self.reasonRules.contains)
  }

  /// The rules about the reason.
  static let reasonRules: [MutationValidator.Rule] = [
    .rationaleTooShort, .rationaleTooLong, .rationaleTooManyBytes, .rationaleControlCharacters,
  ]

  /// Submit is allowed: no failing rule and nothing in flight.
  public var canSubmit: Bool { rules.isEmpty && phase != .pending }

  /// Submit with `endsAt` computed now. The exact write that last failed reuses its key; anything else gets a new key.
  public func submitTapped() {
    showsReasonRules = true
    guard canSubmit else { return }
    let write = write(endsAt: endsAt)
    let key: IdempotencyKey
    if let last, case .failed = phase, last.write == write {
      key = last.key
    } else {
      key = .make()
    }
    send(write, key: key)
  }

  /// Resend the last write with its key.
  public func retry() {
    guard let last, phase != .pending else { return }
    send(last.write, key: last.key)
  }

  // MARK: Private

  private static let alertnameLabel = "alertname"

  private func write(endsAt: Date) -> AlertWrite {
    .silence(matchers: chips.map(\.matcher), endsAt: endsAt, rationale: MutationValidator.trimmed(rationale))
  }

  private func send(_ write: AlertWrite, key: IdempotencyKey) {
    last = (write, key)
    let previous = phase
    phase = .pending
    lastSubmit = Task { @MainActor [weak self] in
      guard let self else { return .alreadyInFlight }
      let outcome = await self.submit(write, key)
      self.phase = AlertWriteControlsModel.phase(after: outcome, write: write, key: key) ?? previous
      return outcome
    }
  }

  private static func seconds(_ duration: Swift.Duration) -> TimeInterval {
    let c = duration.components
    return TimeInterval(c.seconds) + TimeInterval(c.attoseconds) / 1e18
  }
}
