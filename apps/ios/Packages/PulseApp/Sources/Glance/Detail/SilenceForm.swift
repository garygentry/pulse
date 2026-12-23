import AppShell // `AdaptiveStack`
import Foundation
import GlanceCore
import MonitoringCore
import PulseKit
import StatusUI
import SwiftUI

/// The silence form sheet: duration, matcher chips and reason, with one inline message per failing rule.
/// Root id `glance.silenceForm.root`. On an applied write the parent closes the sheet; on failure it stays with the
/// failure line and Retry (same key).
struct SilenceForm: View {
  @Bindable var model: SilenceFormModel
  let controls: AlertWriteControlsModel
  let clock: EstateClock
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      Form {
        durationSection
        matchersSection
        reasonSection
        otherRules
        failureSection
      }
      // The reason field's Return key adds a line, so a drag is the way to hide the keyboard.
      .scrollDismissesKeyboard(.interactively)
      .accessibilityIdentifier("glance.silenceForm.root")
      .navigationTitle(Text(GlanceStrings.silenceFormTitle))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button { dismiss() } label: { Text(GlanceStrings.writeCancel) }
            .accessibilityIdentifier("glance.silenceForm.cancel")
        }
        ToolbarItem(placement: .confirmationAction) {
          WriteButton(title: GlanceStrings.silenceFormSubmit, pendingTitle: GlanceStrings.writeSilencing,
                      isPending: model.phase == .pending, isDisabled: !model.canSubmit, prominent: true,
                      identifier: "glance.silenceForm.submit") { model.submitTapped() }
            .accessibilityHint(reasonHint)
        }
      }
    }
    .interactiveDismissDisabled(model.phase == .pending)
  }

  // MARK: Sections

  private var durationSection: some View {
    Section {
      Picker(selection: $model.duration) {
        Text(GlanceStrings.silenceFormPreset1h).tag(SilenceFormModel.Duration.preset(.oneHour))
          .accessibilityIdentifier("glance.silenceForm.preset.1h")
        Text(GlanceStrings.silenceFormPreset4h).tag(SilenceFormModel.Duration.preset(.fourHours))
          .accessibilityIdentifier("glance.silenceForm.preset.4h")
        Text(GlanceStrings.silenceFormPreset24h).tag(SilenceFormModel.Duration.preset(.oneDay))
          .accessibilityIdentifier("glance.silenceForm.preset.24h")
        Text(GlanceStrings.silenceFormCustom).tag(SilenceFormModel.Duration.custom)
          .accessibilityIdentifier("glance.silenceForm.preset.custom")
      } label: {
        Text(GlanceStrings.silenceFormDuration)
      }
      .pickerStyle(.segmented)
      if model.duration == .custom {
        DatePicker(selection: $model.customEnd, in: model.customRange, displayedComponents: [.date, .hourAndMinute]) {
          Text(GlanceStrings.silenceFormCustomEnd)
        }
        .accessibilityIdentifier("glance.silenceForm.customEnd")
      }
      TimelineView(.periodic(from: .now, by: 30)) { _ in
        Text(GlanceStrings.silenceFormEnds(model.endsAtText))
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("glance.silenceForm.endsAt")
      }
      rules(Self.durationRules)
    } header: {
      Text(GlanceStrings.silenceFormDuration).foregroundStyle(Tone.supportingText)
    }
  }

  private var matchersSection: some View {
    Section {
      ForEach(model.chips) { chip in chipRow(chip) }
      Menu {
        ForEach(model.addableLabels, id: \.name) { matcher in
          Button { model.add(matcher) } label: { Text(GlanceStrings.silenceFormChip(matcher.name, matcher.value)) }
        }
      } label: {
        // The label fills the row, insets included, so a tap anywhere in the row opens the menu.
        Label { Text(GlanceStrings.silenceFormAddMatcher) } icon: { Image(systemName: "plus.circle") }
          .scenePadding(.horizontal)
          .padding(.vertical, 8)
          .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
          .contentShape(Rectangle())
      }
      .listRowInsets(EdgeInsets())
      .disabled(model.addableLabels.isEmpty)
      .accessibilityIdentifier("glance.silenceForm.addMatcher")
      rules(Self.matcherRules)
    } header: {
      Text(GlanceStrings.silenceFormMatchers).foregroundStyle(Tone.supportingText)
    }
  }

  private var reasonSection: some View {
    let count = model.rationaleCount
    return Section {
      TextField(text: $model.rationale, prompt: Text(GlanceStrings.silenceFormReasonPlaceholder), axis: .vertical) {
        Text(GlanceStrings.silenceFormReasonPlaceholder)
      }
      .lineLimit(3...8)
      .accessibilityHint(reasonHint)
      .accessibilityIdentifier("glance.silenceForm.rationale")
      CharacterCounter(count: count.codePoints, max: MutationLimits.rationaleMaxChars,
                       text: GlanceStrings.silenceFormReasonCount(String(count.codePoints), String(count.bytes)),
                       isOver: count.codePoints > MutationLimits.rationaleMaxChars
                         || count.bytes > MutationLimits.silenceCommentMaxBytes)
        .accessibilityIdentifier("glance.silenceForm.rationaleCount")
      rules(SilenceFormModel.reasonRules)
    } header: {
      Text(GlanceStrings.silenceFormReason).foregroundStyle(Tone.supportingText)
    }
  }

  /// Rules that belong to no field (the alert's own identity).
  @ViewBuilder private var otherRules: some View {
    let placed = Set(Self.durationRules + Self.matcherRules + SilenceFormModel.reasonRules)
    let other = model.rules.filter { !placed.contains($0) }
    if !other.isEmpty {
      Section { ForEach(other, id: \.self) { rule in message(rule) } }
    }
  }

  @ViewBuilder private var failureSection: some View {
    if case .failed(_, let retry) = model.phase, let line = controls.statusLine(.silence, clock: clock) {
      Section {
        WriteStatusLine(line: line)
        if retry != nil {
          Button { model.retry() } label: { Text(GlanceStrings.writeRetry) }
            .accessibilityIdentifier("glance.write.silence.retry")
        }
      }
    }
  }

  // MARK: Pieces

  /// The reason rule while its message is not shown yet; empty otherwise.
  private var reasonHint: Text {
    model.hintedRule.map { Text(GlanceStrings.validation($0)) } ?? Text(verbatim: "")
  }

  @ViewBuilder private func chipRow(_ chip: SilenceFormModel.Chip) -> some View {
    let name = chip.matcher.name
    let value = chip.matcher.value
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      chipText(chip, name: name, value: value)
      Spacer(minLength: 0)
      if chip.isRemovable {
        Button { model.remove(chip) } label: {
          Image(systemName: "xmark.circle.fill")
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text(GlanceStrings.silenceFormRemoveChip(name)))
        .accessibilityIdentifier("glance.silenceForm.chip.\(name).remove")
      }
    }
    .accessibilityElement(children: .contain)
  }

  @ViewBuilder private func chipText(_ chip: SilenceFormModel.Chip, name: String, value: String) -> some View {
    let text = Text(GlanceStrings.silenceFormChip(name, value))
      .fixedSize(horizontal: false, vertical: true)
      .accessibilityLabel(Text(GlanceStrings.silenceFormChipLabel(name, value)))
      .accessibilityIdentifier("glance.silenceForm.chip.\(name)")
    if chip.isRemovable {
      text.accessibilityAction(named: Text(GlanceStrings.silenceFormRemove)) { model.remove(chip) }
    } else {
      text.accessibilityHint(Text(GlanceStrings.silenceFormRequired))
    }
  }

  @ViewBuilder private func rules(_ field: [MutationValidator.Rule]) -> some View {
    ForEach(model.visibleRules.filter(field.contains), id: \.self) { rule in message(rule) }
  }

  private func message(_ rule: MutationValidator.Rule) -> some View {
    RuleMessage(rule: rule, identifier: "glance.silenceForm.validation.\(rule)")
  }

  private static let durationRules: [MutationValidator.Rule] = [.endsAtNotFuture, .endsAtTooFar]
  private static let matcherRules: [MutationValidator.Rule] = [
    .matchersCount, .matcherName, .matcherValue, .alertnameRequired, .alertnameMismatch, .duplicateMatcher,
  ]
}
