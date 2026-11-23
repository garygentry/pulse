import MonitoringCore
import SwiftUI

/// The "nothing to show" and "filters hide everything" states, with their specific copy.
struct EmptyListView: View {
  enum Kind: Equatable {
    case empty(EmptyReason)
    case filteredEmpty(activeFilterCount: Int)
    /// Total is 0 and the deciding part is not current: never an all-clear.
    case unavailable(title: LocalizedStringResource, message: LocalizedStringResource)

    static func == (lhs: Kind, rhs: Kind) -> Bool {
      switch (lhs, rhs) {
      case (.empty(let a), .empty(let b)): a == b
      case (.filteredEmpty(let a), .filteredEmpty(let b)): a == b
      case (.unavailable(let t1, let m1), .unavailable(let t2, let m2)):
        String(localized: t1) == String(localized: t2) && String(localized: m1) == String(localized: m2)
      default: false
      }
    }
  }

  let kind: Kind
  /// Shown as a "Clear filters" button for `.filteredEmpty`.
  let onClearFilters: (@MainActor () -> Void)?
  let identifier: String
  /// Screen-specific copy for `.filteredEmpty`; `nil` uses the generic text.
  var filteredCopy: (title: LocalizedStringResource, message: LocalizedStringResource)? = nil
  /// Screen-specific clear button label and identifier; `nil` uses "Clear filters" and `<identifier>.clear`.
  var clearButton: (label: LocalizedStringResource, identifier: String)? = nil

  var body: some View {
    ContentUnavailableView {
      Label { Text(title) } icon: { Image(systemName: symbol) }
    } description: {
      if let message { Text(message) }
    } actions: {
      if case .filteredEmpty = kind, let onClearFilters {
        Button { onClearFilters() } label: { Text(clearButton?.label ?? MonitoringStrings.clearFilters) }
          .buttonStyle(.bordered)
          .accessibilityIdentifier(clearButton?.identifier ?? "\(identifier).clear")
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier(identifier)
  }

  private var title: LocalizedStringResource {
    switch kind {
    case .empty(let reason): MonitoringStrings.emptyTitle(reason)
    case .filteredEmpty: filteredCopy?.title ?? MonitoringStrings.filteredEmptyTitle
    case .unavailable(let title, _): title
    }
  }

  private var message: LocalizedStringResource? {
    switch kind {
    case .empty(let reason): MonitoringStrings.emptyMessage(reason)
    case .filteredEmpty: filteredCopy?.message ?? MonitoringStrings.filteredEmptyMessage
    case .unavailable(_, let message): message
    }
  }

  private var symbol: String {
    switch kind {
    case .empty: "tray"
    case .filteredEmpty: "line.3.horizontal.decrease.circle"
    case .unavailable: "exclamationmark.triangle"
    }
  }
}
