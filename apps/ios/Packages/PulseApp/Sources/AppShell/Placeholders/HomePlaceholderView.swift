import ConnectionStore
import Observation
import OSLog
import PulseKit
import SwiftUI

/// The Overview section's placeholder home. The app target registers it for `.overview`.
///
/// Shows the active server's identity, its connection state, the handshake metadata (contract version and
/// capabilities), the time of the last live event and the time the overview was last refreshed. It shows no monitoring
/// content: the overview body it fetches is discarded.
///
/// Concurrency: a `@MainActor` view; the refetch loop runs in `.task(id:)` and is cancelled on a server switch.
public struct HomePlaceholderView: View {
  @Environment(ConnectionStore.self) private var store
  @State private var model = HomePlaceholderModel()

  /// Reads `ConnectionStore` from the environment.
  public init() {}

  public var body: some View {
    Group {
      if let active = store.active {
        content(for: active)
      } else {
        // Transient: the root switches to onboarding once the last server is gone.
        StateView.loading
      }
    }
    .accessibilityIdentifier("home")
    .task(id: store.active?.id) { await runRefetchLoop() }
  }

  private func content(for active: SavedServer) -> some View {
    let rows = HomeRows(server: active, state: store.state, capabilities: store.capabilities(of: active.id),
                        lastEventAt: store.lastEventAt, lastRefreshedAt: model.lastRefreshedAt)
    return ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        VStack(alignment: .leading, spacing: 4) {
          Text(verbatim: rows.nickname)
            .font(.title2)
            .accessibilityAddTraits(.isHeader)
            .accessibilityLabel(Text(ShellStrings.homeNicknameA11y(rows.nickname)))
            .accessibilityIdentifier("home.nickname")
          Text(verbatim: rows.address)
            .font(.subheadline)
            .foregroundStyle(Tone.supportingText)
            .textSelection(.enabled)
            .accessibilityLabel(Text(ShellStrings.homeAddressA11y(rows.address)))
            .accessibilityIdentifier("home.address")
        }
        .fixedSize(horizontal: false, vertical: true)

        if let presentation = rows.state {
          VStack(alignment: .leading, spacing: 4) {
            StatusLabel(presentation)
              .accessibilityIdentifier("home.state")
            if case .stale(let lastHeard) = store.state {
              LastUpdatedText(since: lastHeard)
            }
          }
        }

        VStack(alignment: .leading, spacing: 12) {
          labelled(ShellStrings.homeContract, value: rows.contract, id: "home.contract")
          labelled(ShellStrings.homeCapabilities, value: rows.capabilities, id: "home.capabilities")
          Text(rows.lastEvent)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("home.lastEvent")
          Text(rows.refreshed)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("home.refreshed")
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding()
    }
  }

  private func labelled(_ label: LocalizedStringResource, value: HomeRows.Value, id: String) -> some View {
    AdaptiveStack(spacing: 8) {
      Text(label)
        .foregroundStyle(Tone.supportingText)
      Group {
        switch value {
        case .text(let text): Text(verbatim: text)
        case .resource(let resource): Text(resource)
        }
      }
      .fixedSize(horizontal: false, vertical: true)
    }
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier(id)
  }

  /// Refetches the overview each time its identity changes, for the server active when the task started.
  private func runRefetchLoop() async {
    let serverID = store.active?.id
    model.reset(for: serverID)  // A switch never shows the previous server's refresh time.
    guard let serverID else { return }
    for await _ in store.identityChanged(.overview) {
      guard let client = store.client else { continue }
      await model.refetch(
        server: serverID,
        isIncompatible: store.state?.isIncompatible ?? false,
        fetch: { () async throws(PulseError) -> Void in _ = try await client.overview() },
        isCurrent: { store.active?.id == serverID },
        reportFailure: { error in store.reportReadFailure(error, view: .overview, server: serverID) }
      )
    }
  }
}

/// The text of the home's rows, computed from the store's values. Internal so tests can check it without a view.
struct HomeRows {
  /// A row value: either verbatim server-supplied text or a localised placeholder.
  enum Value: Equatable {
    case text(String)
    case resource(LocalizedStringResource)
  }

  let nickname: String
  let address: String
  /// `nil` while the store has no state for the active server.
  let state: StatusPresentation?
  let contract: Value
  let capabilities: Value
  let lastEvent: LocalizedStringResource
  let refreshed: LocalizedStringResource

  init(server: SavedServer, state: ConnectionState?, capabilities: [ServerCapability], lastEventAt: Date?,
       lastRefreshedAt: Date?, locale: Locale = .autoupdatingCurrent) {
    nickname = server.nickname
    address = server.baseURL.absoluteString
    self.state = state?.presentation
    contract = server.lastHandshake?.contract.map { .text($0.description) } ?? .resource(ShellStrings.homeValueUnknown)
    self.capabilities = capabilities.isEmpty ? .resource(ShellStrings.homeValueNone)
                                             : .text(capabilities.joined(separator: ", "))
    lastEvent = lastEventAt.map { ShellStrings.homeLastEvent(time: Self.time($0, locale: locale)) }
      ?? ShellStrings.homeLastEventNever
    refreshed = lastRefreshedAt.map { ShellStrings.homeRefreshed(time: Self.time($0, locale: locale)) }
      ?? ShellStrings.homeRefreshedNever
  }

  /// A time with seconds ("10:30:05"), so refreshes a second apart read differently.
  static func time(_ date: Date, locale: Locale) -> String {
    date.formatted(Date.FormatStyle(date: .omitted, time: .standard, locale: locale))
  }
}

/// The refetch-by-identity loop's state: when the overview last refreshed, and for which server. In memory only; the
/// fetched body never reaches it.
@MainActor @Observable
final class HomePlaceholderModel {
  /// When `GET /api/overview` last succeeded for `server`.
  private(set) var lastRefreshedAt: Date?
  /// The server `lastRefreshedAt` belongs to.
  private(set) var server: ServerID?

  @ObservationIgnored private let now: @Sendable () -> Date

  init(now: @escaping @Sendable () -> Date = { Date() }) {
    self.now = now
  }

  /// Resets for a newly active server (or none).
  func reset(for server: ServerID?) {
    self.server = server
    lastRefreshedAt = nil
  }

  /// One refetch for `server`. Skips when `isIncompatible` or when `server` is not the one last reset for. Applies the
  /// result only when the task is not cancelled and `isCurrent()` is still `true` after the await. A failure other
  /// than `.cancelled` is reported once, and the previous refresh time is kept.
  func refetch(
    server: ServerID,
    isIncompatible: Bool,
    fetch: @MainActor () async throws(PulseError) -> Void,
    isCurrent: @MainActor () -> Bool,
    reportFailure: @MainActor (PulseError) -> Void
  ) async {
    guard !isIncompatible, server == self.server else { return }
    let log = Logger.pulse(.connection)
    do throws(PulseError) {
      try await fetch()
      guard !Task.isCancelled, isCurrent(), server == self.server else { return }  // a stale result is dropped
      lastRefreshedAt = now()
      log.debug("home.refetch server=\(server, privacy: .public) result=ok")
    } catch .cancelled {
      return  // never surfaced
    } catch {
      guard isCurrent() else { return }
      reportFailure(error)
      log.debug("home.refetch server=\(server, privacy: .public) result=failed case=\(error.homeCaseName, privacy: .public)")
    }
  }
}

extension PulseError {
  /// The error's case name for logs, matching the names Diagnostics shows.
  fileprivate var homeCaseName: String {
    switch self {
    case .unreachable: "unreachable"
    case .timeout: "timeout"
    case .certificateUntrusted: "certificateUntrusted"
    case .nonPulse: "nonPulse"
    case .notReady: "notReady"
    case .server: "server"
    case .bundle: "bundle"
    case .decoding: "decoding"
    case .incompatible: "incompatible"
    case .cancelled: "cancelled"
    }
  }
}
