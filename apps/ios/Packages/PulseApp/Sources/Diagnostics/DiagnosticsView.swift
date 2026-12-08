import SwiftUI
import AppShell
import ConnectionStore
import PulseKit

/// The diagnostics screen, pushed from Settings. Shows the app version, the contract the app requires, the active
/// server's handshake record and capabilities, the connection state with a live time-in-state, and the last error
/// with its address-redacted cause. Shows the server's nickname, never its address. Renders normally when the server
/// is incompatible.
public struct DiagnosticsView: View {
  @Environment(ConnectionStore.self) private var store
  /// Already ordered. Internal so tests can read it.
  let contributions: [DiagnosticsContribution]

  /// Reads `ConnectionStore` from the environment and uses `AppVersionInfo.main`.
  ///
  /// - Parameter contributions: groups shown after the built-in sections, in `DiagnosticsContribution.ordered(_:)`
  ///   order. Defaults to none.
  public init(contributions: [DiagnosticsContribution] = []) {
    self.contributions = DiagnosticsContribution.ordered(contributions)
  }

  public var body: some View {
    DiagnosticsList(model: DiagnosticsModel(store: store, version: .main), contributions: contributions)
  }
}

/// The list itself; owns the model for the screen's lifetime.
private struct DiagnosticsList: View {
  @State private var model: DiagnosticsModel
  let contributions: [DiagnosticsContribution]

  init(model: @autoclosure () -> DiagnosticsModel, contributions: [DiagnosticsContribution]) {
    _model = State(wrappedValue: model())
    self.contributions = contributions
  }

  var body: some View {
    // Re-evaluates once a second while visible, so time-in-state stays current.
    TimelineView(.periodic(from: .now, by: 1)) { context in
      content(model.snapshot(now: context.date))
    }
    .navigationTitle(Text(DiagnosticsStrings.title))
    .accessibilityIdentifier("diagnostics.root")
  }

  @ViewBuilder
  private func content(_ snapshot: DiagnosticsSnapshot) -> some View {
    List {
      Section {
        DiagnosticsRow(DiagnosticsStrings.appVersion, id: "diagnostics.appVersion") {
          Text(verbatim: snapshot.appVersion.displayString)
        }
        DiagnosticsRow(DiagnosticsStrings.appContract, id: "diagnostics.requiredContract") {
          Text(verbatim: snapshot.requiredContract)
        }
      } header: {
        Text(DiagnosticsStrings.appHeader)
          .foregroundStyle(Tone.supportingText)
      }

      Section {
        if let nickname = snapshot.serverNickname {
          DiagnosticsRow(DiagnosticsStrings.serverName, id: "diagnostics.serverName") {
            Text(verbatim: nickname)
          }
          DiagnosticsRow(DiagnosticsStrings.serverHandshake, id: "diagnostics.handshake") {
            if let handshake = snapshot.handshake {
              StatusLabel(handshake.presentation)
            } else {
              Text(DiagnosticsStrings.valueUnknown)
            }
          }
          DiagnosticsRow(DiagnosticsStrings.serverContract, id: "diagnostics.serverContract") {
            if let contract = snapshot.handshake?.serverContract {
              Text(verbatim: contract)
            } else {
              Text(DiagnosticsStrings.valueUnknown)
            }
          }
          if let checkedAt = snapshot.handshake?.checkedAt {
            DiagnosticsRow(DiagnosticsStrings.serverCheckedAt, id: "diagnostics.checkedAt") {
              Text(checkedAt.formatted(date: .abbreviated, time: .standard))
            }
          }
          DiagnosticsRow(DiagnosticsStrings.serverCapabilities, id: "diagnostics.capabilities") {
            if snapshot.capabilities.isEmpty {
              Text(DiagnosticsStrings.valueNone)
            } else {
              Text(verbatim: snapshot.capabilities.joined(separator: ", "))
            }
          }
        } else {
          Text(DiagnosticsStrings.serverNone)
            .foregroundStyle(Tone.supportingText)
            .accessibilityIdentifier("diagnostics.serverNone")
        }
      } header: {
        Text(DiagnosticsStrings.serverHeader)
          .foregroundStyle(Tone.supportingText)
      }

      Section {
        DiagnosticsRow(DiagnosticsStrings.stateCurrent, id: "diagnostics.state") {
          if let presentation = snapshot.statePresentation {
            StatusLabel(presentation)
          } else {
            Text(DiagnosticsStrings.valueNone)
          }
        }
        if let detail = snapshot.stateDetail {
          DiagnosticsRow(DiagnosticsStrings.stateDetail, id: "diagnostics.stateDetail") {
            Text(verbatim: detail)
          }
        }
        if let timeInState = snapshot.timeInState {
          DiagnosticsRow(DiagnosticsStrings.stateDuration, id: "diagnostics.duration") {
            Text(verbatim: timeInState.formatted(
              .units(allowed: [.hours, .minutes, .seconds], width: .abbreviated)))
          }
        }
        if model.canRetry {
          Button {
            model.retry()
          } label: {
            Text(DiagnosticsStrings.retry)
          }
          .accessibilityIdentifier("diagnostics.retry")
        }
      } header: {
        Text(DiagnosticsStrings.stateHeader)
          .foregroundStyle(Tone.supportingText)
      }

      Section {
        DiagnosticsRow(DiagnosticsStrings.errorCase, id: "diagnostics.error.case") {
          if let error = snapshot.lastError {
            Text(verbatim: error.caseName)
          } else {
            Text(DiagnosticsStrings.valueNone)
          }
        }
        if let cause = snapshot.lastError?.cause, !cause.isEmpty {
          DiagnosticsRow(DiagnosticsStrings.errorCause, id: "diagnostics.error.cause") {
            Text(verbatim: cause)
          }
        }
      } header: {
        Text(DiagnosticsStrings.errorHeader)
          .foregroundStyle(Tone.supportingText)
      }

      Section {
        if snapshot.readFailures.isEmpty {
          Text(DiagnosticsStrings.valueNone)
            .foregroundStyle(Tone.supportingText)
            .accessibilityIdentifier("diagnostics.readFailures.none")
        } else {
          ForEach(snapshot.readFailures) { row in
            ReadFailureRowView(row: row)
              .accessibilityIdentifier("diagnostics.readFailure.\(row.id)")
          }
        }
      } header: {
        // On the header, not the section: a section's identifier replaces its rows' own identifiers.
        Text(DiagnosticsStrings.readFailuresHeader)
          .foregroundStyle(Tone.supportingText)
          .accessibilityIdentifier("diagnostics.readFailures")
      }

      // Feature groups, always after the built-in sections.
      ForEach(contributions) { contribution in
        contribution.content()
      }
    }
  }
}

/// One recent read failure: source, error kind and time, screen, and the redacted cause. Technical identifiers are
/// shown verbatim; the row reads as one VoiceOver element.
private struct ReadFailureRowView: View {
  let row: DiagnosticsSnapshot.ReadFailureRow

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      AdaptiveStack(spacing: 8) {
        Text(verbatim: row.source)
        if row.isHistory {
          Text(DiagnosticsStrings.readFailureHistory)
            .foregroundStyle(Tone.supportingText)
        }
      }
      AdaptiveStack(spacing: 8) {
        Text(verbatim: row.caseName)
        Spacer(minLength: 8)
        Text(row.at.formatted(date: .omitted, time: .standard))
      }
      .foregroundStyle(Tone.supportingText)
      AdaptiveStack(spacing: 8) {
        Text(DiagnosticsStrings.readFailureScreen)
        Text(verbatim: row.screen)
      }
      .foregroundStyle(Tone.supportingText)
      if !row.cause.isEmpty {
        Text(verbatim: row.cause)
          .foregroundStyle(Tone.supportingText)
          .textSelection(.enabled)
      }
    }
    .accessibilityElement(children: .combine)
  }
}

/// A label/value row that stacks vertically at accessibility sizes and reads as one VoiceOver element.
private struct DiagnosticsRow<Value: View>: View {
  private let label: LocalizedStringResource
  private let id: String
  private let value: Value

  init(_ label: LocalizedStringResource, id: String, @ViewBuilder value: () -> Value) {
    self.label = label
    self.id = id
    self.value = value()
  }

  var body: some View {
    AdaptiveStack(spacing: 8) {
      Text(label)
      Spacer(minLength: 8)
      value
        .foregroundStyle(Tone.supportingText)
        .multilineTextAlignment(.trailing)
        .textSelection(.enabled)
    }
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier(id)
  }
}
