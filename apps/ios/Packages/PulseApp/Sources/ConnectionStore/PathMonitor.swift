import Foundation
import Network

/// A path snapshot reduced to what matters for reconnect decisions.
struct NetworkPathSnapshot: Sendable, Equatable {
  let isSatisfied: Bool
  /// `NWPath.isExpensive`, for the `connection.path-change` log only.
  let isExpensive: Bool
  /// Interface names in use, to detect Wi-Fi ↔ cellular changes.
  let interfaces: [String]

  /// Whether `self`, following `previous`, counts as a change the connection should react to: a satisfied path whose
  /// satisfaction or interfaces differ from the previous snapshot. The first delivery is never a change.
  func isReconnectWorthyChange(from previous: NetworkPathSnapshot?) -> Bool {
    guard let previous, isSatisfied else { return false }
    return previous.isSatisfied != isSatisfied || previous.interfaces != interfaces
  }
}

/// Observes network-path changes. `start` may be called again after `stop`.
protocol NetworkPathObserving: AnyObject, Sendable {
  /// Starts delivering snapshots (first one immediately) on an arbitrary queue.
  func start(onChange: @escaping @Sendable (NetworkPathSnapshot) -> Void)
  /// Stops delivery.
  func stop()
}

/// `NWPathMonitor` wrapper. A cancelled `NWPathMonitor` cannot restart, so `start` creates a new one each time.
/// `@unchecked Sendable`: `monitor` is touched only under `lock`.
final class NWPathObserver: NetworkPathObserving, @unchecked Sendable {
  private let lock = NSLock()
  private var monitor: NWPathMonitor?
  private let queue = DispatchQueue(label: "pulse-path-monitor")

  init() {}

  func start(onChange: @escaping @Sendable (NetworkPathSnapshot) -> Void) {
    let next = NWPathMonitor()
    next.pathUpdateHandler = { path in
      onChange(NetworkPathSnapshot(
        isSatisfied: path.status == .satisfied,
        isExpensive: path.isExpensive,
        interfaces: path.availableInterfaces.map(\.name)))
    }
    let previous = lock.withLock { () -> NWPathMonitor? in
      defer { monitor = next }
      return monitor
    }
    previous?.cancel()
    next.start(queue: queue)
  }

  func stop() {
    let current = lock.withLock { () -> NWPathMonitor? in
      defer { monitor = nil }
      return monitor
    }
    current?.cancel()
  }
}
