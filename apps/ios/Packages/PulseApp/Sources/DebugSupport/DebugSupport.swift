#if DEBUG
import Foundation
import OSLog
import PulseKit
import ConnectionStore
#endif

/// The one DebugSupport symbol compiled in every configuration. Release guard tests assert it is `false`.
public enum DebugSupport {
  #if DEBUG
  /// `true`: this build has the debug mock allowance and state override.
  public static let isAvailable = true
  #else
  /// `false`: Release has no debug mechanism at all.
  public static let isAvailable = false
  #endif
}

#if DEBUG
/// Runs the debug launch sequence. Debug builds only.
///
/// DebugSupport cannot name the onboarding add pipeline, so the app target supplies the add step as a closure.
@MainActor
public struct DebugBootstrap {
  /// The parsed launch arguments this bootstrap acts on.
  public let arguments: DebugLaunchArguments
  /// The launch's raw arguments (argv minus argv[0]) behind `arguments`, saved for the next argument-less launch when
  /// `arguments.stickyArguments` is set.
  public let rawArguments: [String]

  public init(arguments: DebugLaunchArguments, rawArguments: [String] = []) {
    self.arguments = arguments
    self.rawArguments = rawArguments
  }

  /// 0. Saves `rawArguments` for the next argument-less launch when `arguments.stickyArguments` is set.
  /// 1. Logs ignored arguments.
  /// 2. If `resetState`: wipes the store before the first load (a failure is logged; the launch continues).
  /// 3. `await start()` — the store's normal initial load.
  /// 4. For each mock server URL, in order: `await prepareMock(url)` (configure the mock before it is contacted), then
  ///    `await addMock(url)` (save, handshake, activate).
  /// 5. If the last URL is saved but not active (it was a duplicate), switches to it.
  /// 6. If a state override is set and a server is active, pins the store's published state.
  public func run(
    store: ConnectionStore,
    start: @MainActor () async -> Void,
    prepareMock: @MainActor (URL) async -> Void = { _ in },
    addMock: @MainActor (URL) async -> Void
  ) async {
    DebugStickyArguments.save(rawArguments, for: arguments)
    let logger = Logger.pulse(.store)
    arguments.logIgnored()
    if !arguments.mockServers.isEmpty {
      let addresses = arguments.mockServers.map(\.absoluteString).joined(separator: ",")
      logger.notice("""
        debug.mock-allowance endpoints=\(arguments.mockServers.count, privacy: .public) \
        address=\(addresses, privacy: .private)
        """)
    }

    if arguments.resetState {
      do {
        try await store.debugResetAll()
        logger.info("debug.reset result=ok")
      } catch {
        logger.error("debug.reset.failed status=\(Self.statusName(error), privacy: .public)")
      }
    }

    await start()

    for url in arguments.mockServers {
      await prepareMock(url)
      await addMock(url)
    }

    if let last = arguments.mockServers.last,
       let saved = store.servers.first(where: { $0.baseURL == last }),
       store.active?.id != saved.id {
      await store.switchTo(saved.id)
    }

    if let override = arguments.stateOverride {
      if store.active != nil {
        store.setDebugStateOverride(override.state(now: .now))
        logger.notice("debug.state-override state=\(override.rawValue, privacy: .public)")
      } else {
        logger.notice("debug.state-override.ignored reason=noServer state=\(override.rawValue, privacy: .public)")
      }
    }
  }

  private static func statusName(_ error: StoreError) -> String {
    switch error {
    case .keychain(let status): String(status)
    default: String(describing: error)
    }
  }
}
#endif
