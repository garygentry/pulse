import AppShell // `AdaptiveStack`, `closesForAppRoutes`
import Foundation
import GlanceCore
import MonitoringCore
import PulseKit
import StatusUI // `Tone`, `StatusLabel`
import SwiftUI

/// The rendered text, tone and symbol for a failed write or a write denial. Detail shows all three; notices and
/// diagnostics reuse `text`. Every switch is exhaustive with no `default`, so a new outcome, refusal reason or denial
/// code is a compile error until it has copy.
public enum WriteOutcomeText {
  /// One rendered failure or denial line.
  public struct Line: Sendable, Equatable {
    /// The user-facing message, with the server nickname filled in.
    public let text: String
    /// The StatusUI tone (`.ok`/`.warn`/`.danger`/`.info`/`.neutral`).
    public let tone: Tone
    /// The SF Symbol name.
    public let symbol: String

    /// Creates a line.
    public init(text: String, tone: Tone, symbol: String) {
      self.text = text
      self.tone = tone
      self.symbol = symbol
    }
  }

  /// The failure line for `outcome`; nil exactly for `.applied` and `.alreadyInFlight`.
  /// `server` is the server nickname; nil renders it as "the server".
  public static func failureText(_ outcome: WriteOutcome, server: String?) -> Line? {
    let name = serverName(server)
    switch outcome {
    case .applied, .alreadyInFlight:
      return nil
    case .timedOut:
      return line(GlanceStrings.outcomeTimedOut, .warn, "clock.badge.exclamationmark")
    case .unreachable:
      return line(GlanceStrings.outcomeUnreachable(name), .danger, "wifi.exclamationmark")
    case .refused(let refusal):
      return refusedLine(refusal, name: name)
    case .failed(let reason):
      return failedLine(reason)
    case .invalid(let rule):
      return line(GlanceStrings.validation(rule), .warn, "exclamationmark.triangle")
    case .notPermitted(.noDevice), .notPermitted(.pushOff), .notPermitted(.notPushServer):
      return line(GlanceStrings.outcomeNeedsPairing, .neutral, "lock")
    case .notPermitted(.unavailable(let denial)):
      return Line(text: denialText(denial, server: server).text, tone: .neutral, symbol: "lock")
    }
  }

  /// The line for a write denial. `server` as for `failureText`. Tone `.neutral` and symbol `lock`, unless the
  /// matching outcome row (cross-origin, proxy refusal, a refused reason) gives its own.
  public static func denialText(_ denial: WriteDenial, server: String?) -> Line {
    let name = serverName(server)
    switch denial {
    case .server(let code):
      return serverDenialLine(code.resolved(fallback: .contractFallback), name: name)
    case .credentialNotReceived:
      return line(GlanceStrings.denialCredentialNotReceived(name), .neutral, "lock")
    case .crossOrigin:
      return refusedLine(.crossOrigin, name: name)
    case .proxyRefused:
      return refusedLine(.proxy, name: name)
    case .unsupported:
      return line(GlanceStrings.denialUnsupported(name), .neutral, "lock")
    case .notPushServer:
      return line(GlanceStrings.detailNotPushServerFootnote, .neutral, "lock")
    case .refused(let reason):
      return outcomeLine(WriteOutcome.mapping(reason: reason), name: name)
    }
  }

  // MARK: Rows

  private static func refusedLine(_ refusal: WriteRefusal, name: String) -> Line {
    switch refusal {
    case .server(.deviceUnauthorized):
      line(GlanceStrings.outcomeDeviceUnauthorized(name), .danger, "xmark.shield")
    case .server(.untrustedIdentity):
      line(GlanceStrings.outcomeUntrustedIdentity(name), .danger, "person.crop.circle.badge.xmark")
    case .server(.capabilityFalse), .server(.writePathDegraded):
      line(GlanceStrings.outcomeWritesUnavailable(name), .warn, "lock")
    case .server:
      line(GlanceStrings.outcomeServerError, .danger, "exclamationmark.octagon")
    case .crossOrigin:
      line(GlanceStrings.outcomeCrossOrigin(name), .danger, "xmark.shield")
    case .proxy:
      line(GlanceStrings.outcomeProxyRefused(name), .danger, "xmark.shield")
    }
  }

  private static func failedLine(_ reason: MutationFailureReason) -> Line {
    switch reason {
    case .alertNotFiring: line(GlanceStrings.outcomeAlertNotFiring, .neutral, "minus.circle")
    case .silenceGone: line(GlanceStrings.outcomeSilenceGone, .neutral, "minus.circle")
    case .conflict: line(GlanceStrings.outcomeConflict, .warn, "exclamationmark.triangle")
    case .invalidRequest: line(GlanceStrings.outcomeInvalidRequest, .danger, "exclamationmark.octagon")
    case .upstreamTimeout: line(GlanceStrings.outcomeUpstreamTimeout, .warn, "clock.badge.exclamationmark")
    case .handler, .server: line(GlanceStrings.outcomeServerError, .danger, "exclamationmark.octagon")
    }
  }

  private static func serverDenialLine(_ code: DeviceWriteDenialCode, name: String) -> Line {
    switch code {
    case .deviceUnrecognised: line(GlanceStrings.denialDeviceUnrecognised(name), .neutral, "lock")
    case .authModeNone: line(GlanceStrings.denialAuthModeNone(name), .neutral, "lock")
    case .noTrustedIdentity: line(GlanceStrings.denialNoTrustedIdentity(name), .neutral, "lock")
    case .pushInactive: line(GlanceStrings.denialPushInactive(name), .neutral, "lock")
    case .writePathDegraded, .capabilityFalse: line(GlanceStrings.denialWritesUnavailable(name), .neutral, "lock")
    }
  }

  /// The failure line of an outcome a server refusal maps to; a mapped reason is never applied or in flight.
  private static func outcomeLine(_ outcome: WriteOutcome, name: String) -> Line {
    failureText(outcome, server: name) ?? line(GlanceStrings.outcomeServerError, .danger, "exclamationmark.octagon")
  }

  // MARK: Helpers

  private static func serverName(_ server: String?) -> String {
    guard let server, !server.isEmpty else { return String(localized: GlanceStrings.writeServerFallback) }
    return server
  }

  private static func line(_ text: LocalizedStringResource, _ tone: Tone, _ symbol: String) -> Line {
    Line(text: String(localized: text), tone: tone, symbol: symbol)
  }
}

// MARK: - Views

/// Write controls for one alert in detail: the pending-retry banner, the unavailable line, Acknowledge or Remove
/// acknowledgement, Silence, one status line per write kind, and the Follow slot. Root id `glance.write.controls`.
///
/// Nothing is shown optimistically: a status line is only ever the server state after an applied write, or a failure.
struct AlertWriteControls: View {
  @Bindable var model: AlertWriteControlsModel
  let alert: ActiveAlert
  let clock: EstateClock
  let follow: AnyView?
  /// False on a server that is not the push server: only the pending-retry banner, earlier write lines and the
  /// Follow slot render, never a control or the unavailable line (the footnote explains why).
  var showsControls: Bool = true

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      pendingRetryBanner
      if showsControls { unavailableLine }
      if showsControls, model.availability.ack { acknowledgeRow }
      WriteKindStatus(model: model, kind: .ack, clock: clock)
      WriteKindStatus(model: model, kind: .removeAck, clock: clock)
      if showsControls, model.availability.silence { silenceRow }
      WriteKindStatus(model: model, kind: .silence, clock: clock)
      WriteKindStatus(model: model, kind: .expireSilence, clock: clock)
      if let follow {
        VStack(alignment: .leading) { follow }
          .accessibilityElement(children: .contain)
          .accessibilityIdentifier("glance.follow.slot")
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("glance.write.controls")
    .onAppear { model.announcementClock = clock }
    .onChange(of: alert, initial: true) { _, new in model.alertChanged(new) }
  }

  // MARK: Rows

  @ViewBuilder private var pendingRetryBanner: some View {
    if let plan = model.pendingRetryPlan {
      VStack(alignment: .leading, spacing: 8) {
        StatusLabel(StatusPresentation(tone: .warn, label: GlanceStrings.writePendingRetry,
                                       symbol: "exclamationmark.triangle"))
        AdaptiveStack(spacing: 8) {
          Button {
            if model.retryPending() == .silenceAgain { model.openSilenceForm(alert: alert, clock: clock) }
          } label: {
            Text(plan == .silenceAgain ? GlanceStrings.writeSilenceAgain : GlanceStrings.writeRetry)
          }
          .buttonStyle(.bordered)
          .accessibilityIdentifier("glance.write.pendingRetry.retry")
          Button { model.dismissPendingRetry() } label: { Text(GlanceStrings.writeDismiss) }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("glance.write.pendingRetry.dismiss")
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("glance.write.pendingRetry")
    }
  }

  @ViewBuilder private var unavailableLine: some View {
    let availability = model.availability
    if !availability.ack, !availability.silence, let reason = availability.reason {
      let line = WriteOutcomeText.denialText(reason, server: model.serverName)
      StatusLabel(StatusPresentation(tone: .neutral, label: GlanceStrings.writeLine(line.text), symbol: "lock"))
        .accessibilityIdentifier("glance.write.unavailable")
    }
  }

  @ViewBuilder private var acknowledgeRow: some View {
    if alert.ack == nil {
      VStack(alignment: .leading, spacing: 8) {
        AdaptiveStack(spacing: 8) {
          WriteButton(title: GlanceStrings.writeAcknowledge, pendingTitle: GlanceStrings.writeAcknowledging,
                      isPending: model.isPending(.ack), isDisabled: !model.noteRules.isEmpty, prominent: true,
                      identifier: "glance.write.ack") { model.acknowledge() }
          Button { model.isNoteExpanded.toggle() } label: {
            Label { Text(GlanceStrings.writeAddNote) } icon: {
              Image(systemName: model.isNoteExpanded ? "chevron.down" : "chevron.right")
            }
          }
          .buttonStyle(.borderless)
          .accessibilityIdentifier("glance.write.ack.noteToggle")
        }
        if model.isNoteExpanded { noteField }
      }
    } else {
      WriteButton(title: GlanceStrings.writeRemoveAck, pendingTitle: GlanceStrings.writeRemoving,
                  isPending: model.isPending(.removeAck), identifier: "glance.write.removeAck") {
        model.isRemoveAckConfirming = true
      }
    }
  }

  @ViewBuilder private var noteField: some View {
    let count = MutationValidator.trimmed(model.note).unicodeScalars.count
    VStack(alignment: .leading, spacing: 6) {
      TextField(text: $model.note, prompt: Text(GlanceStrings.writeNotePlaceholder), axis: .vertical) {
        Text(GlanceStrings.writeNotePlaceholder)
      }
      .lineLimit(1...4)
      .textFieldStyle(.roundedBorder)
      .accessibilityIdentifier("glance.write.ack.note")
      CharacterCounter(count: count, max: MutationLimits.noteMaxChars,
                       text: GlanceStrings.writeCounter(String(count), String(MutationLimits.noteMaxChars)),
                       isOver: count > MutationLimits.noteMaxChars)
        .accessibilityIdentifier("glance.write.ack.noteCount")
      ForEach(model.noteRules, id: \.self) { rule in RuleMessage(rule: rule, identifier: nil) }
    }
  }

  @ViewBuilder private var silenceRow: some View {
    VStack(alignment: .leading, spacing: 6) {
      WriteButton(title: GlanceStrings.writeSilence, pendingTitle: GlanceStrings.writeSilencing,
                  isPending: model.isPending(.silence), isDisabled: !model.canSilence,
                  identifier: "glance.write.silence") { model.openSilenceForm(alert: alert, clock: clock) }
      if let why = model.silenceDisabledText {
        StatusLabel(StatusPresentation(tone: .neutral, label: GlanceStrings.writeLine(why), symbol: "info.circle",
                                       variant: .dot))
      }
    }
  }
}

/// Presents everything the write controls of `model` open: the silence form, the expire sheet and the
/// remove-acknowledgement confirmation. It sits outside detail's lazy content (`AlertDetailAccessoryProvider.sheetHost`),
/// because a presentation attached to a lazy row closes when the row is unloaded.
///
/// The confirmation is an alert rather than a confirmation dialog for the reason `StopFollowingPicker` gives.
struct WriteSheetHost: View {
  @Bindable var model: AlertWriteControlsModel
  let clock: EstateClock

  var body: some View {
    Color.clear
      .sheet(item: $model.silenceForm) { form in
        SilenceForm(model: form, controls: model, clock: clock)
          .closesForAppRoutes()
      }
      .sheet(item: $model.expiring) { expire in
        ExpireSilenceSheet(model: expire, controls: model, clock: clock)
          .closesForAppRoutes()
      }
      .alert(Text(GlanceStrings.writeRemoveAckTitle), isPresented: $model.isRemoveAckConfirming) {
        Button(role: .destructive) { model.confirmRemoveAck() } label: { Text(GlanceStrings.writeRemoveAckConfirm) }
          .accessibilityIdentifier("glance.write.removeAck.confirm")
        Button(role: .cancel) {} label: { Text(GlanceStrings.writeCancel) }
      } message: {
        Text(GlanceStrings.writeRemoveAckMessage)
      }
      .closesForAppRoutes(isPresented: $model.isRemoveAckConfirming)
  }
}

/// The status line under one write kind, with Retry and Dismiss after a failure. Ids `glance.write.<kind>.status`,
/// `.retry`, `.dismiss`.
struct WriteKindStatus: View {
  let model: AlertWriteControlsModel
  let kind: AlertWriteKind
  let clock: EstateClock

  var body: some View {
    if let line = model.statusLine(kind, clock: clock) {
      VStack(alignment: .leading, spacing: 6) {
        WriteStatusLine(line: line)
          .accessibilityIdentifier("glance.write.\(kind.rawValue).status")
        if case .failed(_, let retry)? = model.phases[kind] {
          AdaptiveStack(spacing: 8) {
            if retry != nil {
              Button { model.retry(kind) } label: { Text(GlanceStrings.writeRetry) }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("glance.write.\(kind.rawValue).retry")
            }
            Button { model.dismissFailure(kind) } label: { Text(GlanceStrings.writeDismiss) }
              .buttonStyle(.borderless)
              .accessibilityIdentifier("glance.write.\(kind.rawValue).dismiss")
          }
        }
      }
    }
  }
}

/// A rendered write line as a `StatusLabel`: tone, symbol and text. At accessibility sizes it has no outline: inside one
/// there is no width for a date, which would break between two digits.
struct WriteStatusLine: View {
  let line: WriteOutcomeText.Line
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    StatusLabel(StatusPresentation(tone: line.tone, label: GlanceStrings.writeLine(line.text), symbol: line.symbol,
                                   variant: dynamicTypeSize.isAccessibilitySize ? .dot : .soft))
  }
}

/// A write button. While pending it shows a spinner and the pending text as one element and is disabled, so
/// VoiceOver reads the pending text as not enabled.
struct WriteButton: View {
  let title: LocalizedStringResource
  let pendingTitle: LocalizedStringResource
  let isPending: Bool
  var isDisabled = false
  var prominent = false
  var role: ButtonRole?
  let identifier: String
  let action: () -> Void

  var body: some View {
    let button = Button(role: role, action: action) {
      if isPending {
        HStack(spacing: 8) {
          ProgressView()
          Text(pendingTitle).fixedSize(horizontal: false, vertical: true)
        }
      } else {
        Text(title).fixedSize(horizontal: false, vertical: true)
      }
    }
    .disabled(isPending || isDisabled)
    .accessibilityLabel(Text(isPending ? pendingTitle : title))
    .accessibilityIdentifier(identifier)
    if prominent {
      button.buttonStyle(.borderedProminent)
    } else {
      button.buttonStyle(.bordered)
    }
  }
}

/// "n/max" under a text field, warn-toned when over, read as "n of max characters".
struct CharacterCounter: View {
  let count: Int
  let max: Int
  let text: LocalizedStringResource
  let isOver: Bool

  var body: some View {
    Text(text)
      .font(.footnote.monospacedDigit())
      .foregroundStyle(isOver ? AnyShapeStyle(Tone.warn.foreground) : AnyShapeStyle(Tone.supportingText))
      .fixedSize(horizontal: false, vertical: true)
      .accessibilityLabel(Text(GlanceStrings.writeCounterLabel(String(count), String(max))))
  }
}

/// One inline validation message.
struct RuleMessage: View {
  let rule: MutationValidator.Rule
  let identifier: String?

  var body: some View {
    let label = StatusLabel(StatusPresentation(tone: .warn, label: GlanceStrings.validation(rule),
                                               symbol: "exclamationmark.triangle", variant: .dot))
    if let identifier {
      label.accessibilityIdentifier(identifier)
    } else {
      label
    }
  }
}

// MARK: - Expire

/// The Expire button under one listed silence (`glance.write.expire.<silenceIndex>`). It opens the expire sheet for
/// that silence, which `WriteSheetHost` presents.
struct ExpireSilenceButton: View {
  let model: AlertWriteControlsModel
  let silence: ActiveSilence
  /// The silence's row index in detail, matching `alertDetail.silence.<index>`.
  let index: Int

  var body: some View {
    WriteButton(title: GlanceStrings.writeExpire, pendingTitle: GlanceStrings.writeExpiring,
                isPending: model.expiring?.id == silence.id && model.expiring?.isPending == true,
                isDisabled: model.isPending(.expireSilence),
                identifier: "glance.write.expire.\(index)") {
      model.openExpire(silence)
    }
  }
}

/// Confirms expiring one silence, with an optional reason. Dismisses when applied; on failure it stays with the
/// failure line and Retry (same key).
struct ExpireSilenceSheet: View {
  @Bindable var model: ExpireSilenceModel
  let controls: AlertWriteControlsModel
  let clock: EstateClock
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    let count = MutationValidator.trimmed(model.reason).unicodeScalars.count
    NavigationStack {
      Form {
        if let end = model.silence.endsAt.date {
          Section {
            Text(GlanceStrings.expireEnds(clock.format(end))).fixedSize(horizontal: false, vertical: true)
          }
        }
        Section {
          TextField(text: $model.reason, prompt: Text(GlanceStrings.expireReasonPlaceholder), axis: .vertical) {
            Text(GlanceStrings.expireReasonPlaceholder)
          }
          .lineLimit(2...6)
          .accessibilityIdentifier("glance.expire.reason")
          CharacterCounter(count: count, max: MutationLimits.rationaleMaxChars,
                           text: GlanceStrings.writeCounter(String(count), String(MutationLimits.rationaleMaxChars)),
                           isOver: count > MutationLimits.rationaleMaxChars)
          ForEach(model.rules, id: \.self) { rule in
            RuleMessage(rule: rule, identifier: "glance.expire.validation.\(rule)")
          }
        }
        if case .failed(_, let retry) = model.phase, let line = controls.statusLine(.expireSilence, clock: clock) {
          Section {
            WriteStatusLine(line: line)
            if retry != nil {
              Button { model.retry() } label: { Text(GlanceStrings.writeRetry) }
                .accessibilityIdentifier("glance.write.expireSilence.retry")
            }
          }
        }
        Section {
          WriteButton(title: GlanceStrings.expireConfirm, pendingTitle: GlanceStrings.writeExpiring,
                      isPending: model.isPending, isDisabled: !model.canConfirm, role: .destructive,
                      identifier: "glance.expire.confirm") { model.confirm() }
        }
      }
      // The reason field's Return key adds a line, so a drag is the way to hide the keyboard.
      .scrollDismissesKeyboard(.interactively)
      .navigationTitle(Text(GlanceStrings.expireTitle))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button { dismiss() } label: { Text(GlanceStrings.writeCancel) }
            .accessibilityIdentifier("glance.expire.cancel")
        }
      }
    }
    .interactiveDismissDisabled(model.isPending)
  }
}
