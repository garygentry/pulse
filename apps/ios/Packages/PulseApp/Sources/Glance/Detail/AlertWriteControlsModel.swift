import Foundation
import GlanceCore
import MonitoringCore
import Observation
import PulseKit
import StatusUI
import SwiftUI // `AccessibilityNotification.Announcement`

/// Per-alert write state for alert detail: one phase per write kind, the ack note, and the sheets it opens.
///
/// Nothing here is optimistic: a `.result` phase is only ever built from the snapshot inside a
/// `WriteOutcome.applied`, which the coordinator fills from a re-read after the server answered 2xx.
///
/// Concurrency: `@MainActor @Observable`. Every write goes through `WriteCoordinator.perform`, which owns the
/// in-flight gate, the deadline race and the re-read.
@MainActor @Observable
public final class AlertWriteControlsModel {
  /// What one control shows.
  public enum Phase: Equatable, Sendable {
    /// Nothing to show.
    case idle
    /// The write is in flight.
    case pending
    /// Server state after an applied write.
    case result(ResultText)
    /// A non-applied outcome, with how to retry it.
    case failed(outcome: WriteOutcome, retry: RetryPlan?)
  }

  /// How Retry re-sends.
  public enum RetryPlan: Equatable, Sendable {
    /// Same key, same body.
    case resend(AlertWrite, IdempotencyKey)
    /// Body unknown: open the silence form, fresh key.
    case silenceAgain
  }

  /// The server state shown after an applied write.
  public enum ResultText: Equatable, Sendable {
    /// Acknowledged by someone, at a time when the server reported one.
    case acknowledgedBy(String, at: Date?)
    /// No acknowledgement.
    case notAcknowledged
    /// Silenced until the latest end of the alert's silences.
    case silencedUntil(Date)
    /// No silence applies.
    case notSilenced
    /// The expired silence is gone; other silences still apply.
    case silenceExpired
    /// The alert left the active list.
    case noLongerActive
    /// 2xx, but the re-read did not finish within the budget. Server-confirmed, not optimistic.
    case appliedRefreshing

    /// The result for an applied `write` of `kind`, from the post-write `snapshot` only.
    public static func make(_ kind: AlertWriteKind, _ write: AlertWrite,
                            _ snapshot: AlertSnapshotAfterWrite?) -> ResultText {
      guard let snapshot else { return .appliedRefreshing }
      guard let alert = snapshot.alert else { return .noLongerActive }
      switch kind {
      case .ack, .removeAck:
        guard let ack = alert.ack else { return .notAcknowledged }
        return .acknowledgedBy(ack.by, at: ack.at.date)
      case .silence:
        return latestEnd(snapshot.silences).map(ResultText.silencedUntil) ?? .notSilenced
      case .expireSilence:
        let expiredID: String? = if case .expireSilence(let id, _) = write { id } else { nil }
        let remaining = snapshot.silences
        if let expiredID, remaining.contains(where: { $0.id == expiredID }) {
          return latestEnd(remaining).map(ResultText.silencedUntil) ?? .notSilenced
        }
        return remaining.isEmpty ? .notSilenced : .silenceExpired
      }
    }

    /// The rendered line for this result after a write of `kind`; times through `clock`.
    public func line(kind: AlertWriteKind, clock: EstateClock) -> WriteOutcomeText.Line {
      switch self {
      case .appliedRefreshing:
        return Self.render(GlanceStrings.resultRefreshing, .ok, "checkmark.circle")
      case .noLongerActive:
        return Self.render(GlanceStrings.resultNoLongerActive, .neutral, "minus.circle")
      case .acknowledgedBy(let by, let at):
        let text = at.map { GlanceStrings.resultAcknowledgedByAt(by, clock.format($0)) }
          ?? GlanceStrings.resultAcknowledgedBy(by)
        return Self.render(text, .ok, "checkmark.circle")
      case .notAcknowledged:
        return Self.render(GlanceStrings.resultNotAcknowledged, .neutral, "circle")
      case .silencedUntil(let end):
        return Self.render(GlanceStrings.resultSilencedUntil(clock.format(end)), .info, "bell.slash")
      case .silenceExpired:
        return Self.render(GlanceStrings.resultSilenceExpired, .ok, "checkmark.circle")
      case .notSilenced:
        return kind == .silence
          ? Self.render(GlanceStrings.resultNotSilenced, .warn, "exclamationmark.triangle")
          : Self.render(GlanceStrings.resultNotSilenced, .ok, "checkmark.circle")
      }
    }

    private static func latestEnd(_ silences: [ActiveSilence]) -> Date? {
      silences.compactMap(\.endsAt.date).max()
    }

    private static func render(_ text: LocalizedStringResource, _ tone: Tone, _ symbol: String) -> WriteOutcomeText.Line {
      WriteOutcomeText.Line(text: String(localized: text), tone: tone, symbol: symbol)
    }
  }

  /// The alert and server the controls write to.
  public let target: AlertWriteTarget
  /// The phase per write kind; absent means idle.
  public private(set) var phases: [AlertWriteKind: Phase] = [:]
  /// The ack note being typed (≤ 280 code points after trim).
  public var note: String = ""
  /// The note field is shown.
  public var isNoteExpanded = false
  /// The remove-acknowledgement confirmation is shown.
  public var isRemoveAckConfirming = false
  /// The open silence form, if any.
  public var silenceForm: SilenceFormModel?
  /// The open expire sheet, if any.
  public var expiring: ExpireSilenceModel?
  /// The estate clock used for times in VoiceOver announcements. Detail sets it from its session.
  @ObservationIgnored public var announcementClock: EstateClock = .utc

  @ObservationIgnored private let coordinator: WriteCoordinator
  @ObservationIgnored private let now: @MainActor () -> Date
  @ObservationIgnored private let announce: @MainActor (String) -> Void
  /// The newest write started by a tap. Tests await it.
  @ObservationIgnored private(set) var lastSubmit: Task<WriteOutcome, Never>?

  /// Controls for `target`, writing through `coordinator`.
  public convenience init(target: AlertWriteTarget, coordinator: WriteCoordinator) {
    self.init(target: target, coordinator: coordinator, now: { Date() },
              announce: { AccessibilityNotification.Announcement($0).post() })
  }

  /// Test seam: the wall clock for the silence form and the VoiceOver announcement sink.
  init(target: AlertWriteTarget, coordinator: WriteCoordinator, now: @escaping @MainActor () -> Date,
       announce: @escaping @MainActor (String) -> Void) {
    self.target = target
    self.coordinator = coordinator
    self.now = now
    self.announce = announce
  }

  /// The target server's nickname, for failure and denial copy; nil renders as "the server".
  public var serverName: String? { coordinator.nickname(for: target.server) }

  /// What detail may offer for this alert now.
  public var availability: WriteAvailability { coordinator.availability(for: target) }

  /// True while a write of `kind` is in flight, from this view or elsewhere.
  public func isPending(_ kind: AlertWriteKind) -> Bool {
    coordinator.isInFlight(target, kind: kind) || phases[kind] == .pending
  }

  /// The failing note rules for the current note.
  public var noteRules: [MutationValidator.Rule] {
    MutationValidator.validate(.ack(note: note), fingerprint: target.fingerprint, alertName: nil, now: now())
      .filter { $0 == .noteTooLong || $0 == .noteControlCharacters }
  }

  /// Silence can be offered: the server allows it and the alert has an `alertname` label.
  public var canSilence: Bool { availability.silence && target.alertName != nil }

  /// Why Silence is disabled although the server allows it (the alert has no `alertname` label).
  public var silenceDisabledText: String? {
    availability.silence && target.alertName == nil ? String(localized: GlanceStrings.detailNoAlertname) : nil
  }

  /// A retry handed over by a notice tap, if any.
  public var pendingRetry: PendingRetry? {
    coordinator.pendingRetry(server: target.server, fingerprint: target.fingerprint)
  }

  /// How Retry would resolve `pendingRetry`.
  public var pendingRetryPlan: RetryPlan? {
    guard let pending = pendingRetry else { return nil }
    if let known = coordinator.attemptedWrite(for: pending.key) { return .resend(known, pending.key) }
    switch pending.action {
    case .ack: return .resend(.ack(note: nil), pending.key)
    case .removeAck: return .resend(.removeAck, pending.key)
    case .silence, .expireSilence: return .silenceAgain
    }
  }

  /// The rendered status line for `kind`; nil when idle or pending.
  public func statusLine(_ kind: AlertWriteKind, clock: EstateClock) -> WriteOutcomeText.Line? {
    switch phases[kind] ?? .idle {
    case .idle, .pending: nil
    case .result(let result): result.line(kind: kind, clock: clock)
    case .failed(let outcome, _): WriteOutcomeText.failureText(outcome, server: coordinator.nickname(for: target.server))
    }
  }

  // MARK: Actions

  /// Acknowledge with the trimmed note (nil when empty). Does nothing while a note rule fails.
  public func acknowledge() {
    guard noteRules.isEmpty else { return }
    let trimmed = MutationValidator.trimmed(note)
    start(.ack(note: trimmed.isEmpty ? nil : trimmed), key: .make()) { [weak self] outcome in
      guard case .applied = outcome else { return }
      self?.note = ""
      self?.isNoteExpanded = false
    }
  }

  /// The confirmation dialog's destructive button.
  public func confirmRemoveAck() {
    isRemoveAckConfirming = false
    start(.removeAck, key: .make())
  }

  /// Open the silence form for `alert`. Never opens when the alert has no `alertname` label.
  public func openSilenceForm(alert: ActiveAlert, clock: EstateClock) {
    guard target.alertName != nil, SilenceScope.default(labels: alert.labels) != nil else { return }
    silenceForm = SilenceFormModel(alert: alert, target: target, clock: clock, now: now) { [weak self] write, key in
      guard let self else { return .alreadyInFlight }
      let outcome = await self.submit(write, key: key)
      if case .applied = outcome { self.silenceForm = nil }
      return outcome
    }
  }

  /// Open the expire sheet for a listed silence.
  public func openExpire(_ silence: ActiveSilence) {
    expiring = ExpireSilenceModel(silence: silence) { [weak self] write, key in
      guard let self else { return .alreadyInFlight }
      let outcome = await self.submit(write, key: key)
      if case .applied = outcome { self.expiring = nil }
      return outcome
    }
  }

  /// Send `write` under `key` and set the phase from the outcome. The deadline is minted before any await.
  @discardableResult
  public func submit(_ write: AlertWrite, key: IdempotencyKey) async -> WriteOutcome {
    let kind = write.kind
    let deadline = coordinator.deadline()
    let previous = phases[kind] ?? .idle
    phases[kind] = .pending
    let outcome = await coordinator.perform(write, on: target, key: key, deadline: deadline, origin: .detail)
    guard let next = Self.phase(after: outcome, write: write, key: key) else {
      phases[kind] = previous
      return outcome
    }
    phases[kind] = next
    if let line = statusLine(kind, clock: announcementClock) { announce(line.text) }
    return outcome
  }

  /// Retry a failed `kind` with the same key and body.
  public func retry(_ kind: AlertWriteKind) {
    guard case .failed(_, .resend(let write, let key))? = phases[kind] else { return }
    start(write, key: key)
  }

  /// Resolve the pending retry and clear it. A known or rebuildable body is resent with the pending key;
  /// otherwise the plan is `.silenceAgain` and the caller opens the silence form (fresh key).
  @discardableResult
  public func retryPending() -> RetryPlan? {
    let plan = pendingRetryPlan
    guard plan != nil else { return nil }
    coordinator.clearPendingRetry(server: target.server, fingerprint: target.fingerprint)
    if case .resend(let write, let key)? = plan { start(write, key: key) }
    return plan
  }

  /// Dismiss the pending-retry banner without retrying.
  public func dismissPendingRetry() {
    coordinator.clearPendingRetry(server: target.server, fingerprint: target.fingerprint)
  }

  /// Hide a failed line.
  public func dismissFailure(_ kind: AlertWriteKind) {
    guard case .failed? = phases[kind] else { return }
    phases[kind] = nil
  }

  // MARK: Shared

  /// The phase after `outcome`; nil for `.alreadyInFlight` (restore the previous phase).
  /// `.result` is only ever built from an applied snapshot.
  static func phase(after outcome: WriteOutcome, write: AlertWrite, key: IdempotencyKey) -> Phase? {
    switch outcome {
    case .alreadyInFlight:
      return nil
    case .applied(let snapshot):
      return .result(.make(write.kind, write, snapshot))
    case .invalid, .notPermitted:
      return .failed(outcome: outcome, retry: nil)
    case .timedOut, .unreachable, .refused, .failed:
      return .failed(outcome: outcome, retry: .resend(write, key))
    }
  }

  private func start(_ write: AlertWrite, key: IdempotencyKey,
                     then: (@MainActor (WriteOutcome) -> Void)? = nil) {
    lastSubmit = Task { @MainActor [weak self] in
      guard let self else { return .alreadyInFlight }
      let outcome = await self.submit(write, key: key)
      then?(outcome)
      return outcome
    }
  }
}

/// The expire sheet for one silence. Confirm mints a fresh key; Retry reuses it.
@MainActor @Observable
public final class ExpireSilenceModel: Identifiable {
  /// The silence to expire, as listed when the sheet opened. Kept here because its row can go away meanwhile.
  public let silence: ActiveSilence
  /// The silence id.
  public let id: String
  /// The optional reason (10–500 characters when present).
  public var reason: String = ""
  /// The sheet's state.
  public private(set) var phase: AlertWriteControlsModel.Phase = .idle

  @ObservationIgnored private let submit: @MainActor (AlertWrite, IdempotencyKey) async -> WriteOutcome
  @ObservationIgnored private var last: (write: AlertWrite, key: IdempotencyKey)?
  /// The newest send. Tests await it.
  @ObservationIgnored private(set) var lastSubmit: Task<WriteOutcome, Never>?

  /// A sheet for `silence`, sending through `submit`.
  init(silence: ActiveSilence, submit: @escaping @MainActor (AlertWrite, IdempotencyKey) async -> WriteOutcome) {
    self.silence = silence
    self.id = silence.id
    self.submit = submit
  }

  /// The failing reason rules; an empty reason passes.
  public var rules: [MutationValidator.Rule] { MutationValidator.rationaleRules(reason, required: false) }

  /// True while the reason passes and nothing is in flight.
  public var canConfirm: Bool { rules.isEmpty && !isPending }

  /// True while the expire is in flight.
  public var isPending: Bool { phase == .pending }

  /// Expire with a fresh key.
  public func confirm() {
    guard canConfirm else { return }
    let trimmed = MutationValidator.trimmed(reason)
    send(.expireSilence(id: id, reason: trimmed.isEmpty ? nil : trimmed), key: .make())
  }

  /// Resend the last expire with the same key and body.
  public func retry() {
    guard let last, !isPending else { return }
    send(last.write, key: last.key)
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
}
