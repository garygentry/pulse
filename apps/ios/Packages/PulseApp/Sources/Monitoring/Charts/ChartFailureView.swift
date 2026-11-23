import AppShell
import MonitoringCore
import PulseKit
import SwiftUI

/// The in-place message for one failed chart. The rest of the screen is unaffected, and the failure never reaches
/// the connection state.
struct ChartFailureView: View {
  /// What the failure view offers.
  enum Action: Equatable {
    /// Refetch through `loader.retry()`.
    case retry
    /// Switch the chart to a supported range.
    case showRange(RangeID)
    /// Nothing: not retryable, or an overloaded wait is pending.
    case none
  }

  let failure: HistoryFailure
  let loader: HistoryLoader
  /// The chart's title, for the spoken text.
  let title: String
  /// `chart.<query>[.<n>]`.
  let identifierRoot: String
  /// The plot's height, so a failure does not shift the screen.
  let height: CGFloat

  var body: some View {
    let message = Self.message(for: failure)
    VStack(alignment: .leading, spacing: 8) {
      VStack(alignment: .leading, spacing: 4) {
        StatusLabel(StatusTables.availability(.known(.unavailable)))
        Text(verbatim: message).font(.subheadline).fixedSize(horizontal: false, vertical: true)
        if let wait = Self.waitSeconds(failure) {
          Text(MonitoringStrings.chartRetryingIn(wait)).font(.footnote).foregroundStyle(Tone.supportingText)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text(MonitoringStrings.chartFailureA11y(title, message)))
      .accessibilityValue(Text(verbatim: failure.code ?? "transport"))
      .accessibilityIdentifier("\(identifierRoot).failure")
      switch Self.action(for: failure, waitingForOverload: loader.isWaitingForOverload) {
      case .retry:
        Button { loader.retry() } label: { Text(MonitoringStrings.chartRetry) }
          .buttonStyle(.bordered)
          .accessibilityIdentifier("\(identifierRoot).retry")
      case .showRange(let range):
        Button { loader.range = range } label: {
          Text(MonitoringStrings.chartShowRange(String(localized: MonitoringStrings.chartRange(range))))
        }
        .buttonStyle(.bordered)
        .accessibilityLabel(Text(MonitoringStrings.chartShowRange(
          String(localized: MonitoringStrings.chartRangeSpoken(range)))))
        .accessibilityIdentifier("\(identifierRoot).showRange")
      case .none:
        EmptyView()
      }
    }
    .frame(maxWidth: .infinity, minHeight: height, alignment: .topLeading)
  }

  /// "Show <suggested>" for an unsupported range with a suggestion; otherwise Retry when the failure is retryable
  /// and no overloaded wait is pending.
  static func action(for failure: HistoryFailure, waitingForOverload: Bool) -> Action {
    if case .rangeUnsupported(let suggested?) = failure { return .showRange(suggested) }
    guard failure.isRetryable, !waitingForOverload else { return .none }
    return .retry
  }

  /// The failure's message, from the history failure copy.
  static func message(for failure: HistoryFailure) -> String {
    switch failure {
    case .generic(let message) where !message.isEmpty: message
    case .generic, .transport: String(localized: MonitoringStrings.historyUnavailable)
    case .bundle(let kind): String(localized: MonitoringStrings.bundleError(kind: kind))
    case .omitted: ""
    case .overloaded, .rangeUnsupported, .sourceUnavailable, .sourceTimeout, .targetNotFound, .notApplicable,
         .modelChanged, .limitExceeded, .cancelledByServer:
      String(localized: MonitoringStrings.historyError(code: failure.code ?? ""))
    }
  }

  /// The overloaded wait in whole seconds: `max(retryAfter ?? 1 s, 1 s)`; `nil` for other failures.
  static func waitSeconds(_ failure: HistoryFailure) -> Int? {
    guard case .overloaded(let retryAfter) = failure else { return nil }
    let wait = max(retryAfter ?? MonitoringTiming.overloadedRetryFloor, MonitoringTiming.overloadedRetryFloor)
    let parts = wait.components
    return Int(parts.seconds) + (parts.attoseconds > 0 ? 1 : 0)
  }
}
