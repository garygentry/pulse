/// English connection-state texts, copied from AppShell's `ShellStrings.swift` (state labels and banner texts) and
/// tones from `ConnectionStatePresentation.swift`. The UI test bundle cannot import AppShell, so drift shows as a
/// test that waits for a label that never appears.
enum StateText {
  // MARK: State labels (`connection.*`)

  static let connecting = "Connecting"
  static let serverStarting = "Server is starting"
  static let live = "Live"
  static let stale = "Stale"
  static let unreachable = "Unreachable"
  static let certificate = "Certificate not trusted"
  static let unhealthy = "Server unhealthy"
  static let incompatibleUpdateApp = "Incompatible: update app"
  static let incompatibleUpdateServer = "Incompatible: update server"

  // MARK: Banner titles and messages (`banner.*`)

  static let staleTitle = "Live updates paused"
  static let unreachableTitle = "Can't reach the server"
  /// Both causes of `banner.unreachable.message`.
  static let unreachableNetworkCause = "may not be on the server's private network"
  static let unreachableDownCause = "the server may be down"
  static let certificateTitle = "Certificate not trusted"
  static let unhealthyTitle = "Server unhealthy"
  /// `banner.unhealthy.bundle` without its argument.
  static let unhealthyBundlePrefix = "The estate bundle failed to load:"
  static let unhealthyNonPulse = "The server responded with an authentication or non-Pulse page."
  static let incompatibleTitle = "Incompatible version"
  static let incompatibleUpdateAppMessage = "Update the app to connect."
  static let incompatibleUpdateServerMessage = "Update the server to connect."

  // MARK: Tones (`Tone` raw values)

  enum Tone {
    static let ok = "ok"
    static let warn = "warn"
    static let danger = "danger"
    static let pending = "pending"
    static let neutral = "neutral"
  }
}
