import Foundation

/// Errors from persistent-store operations. Never shown raw; Settings shows a generic "couldn't save" message.
public enum StoreError: Error, Sendable, Equatable {
  /// A Keychain call failed with this `OSStatus`.
  case keychain(OSStatus)
  /// The stored record could not be decoded; the store starts empty and logs it.
  case corruptRecord
  /// The id is not in the saved list.
  case unknownServer(ServerID)
  /// An attachment namespace or key is empty or contains `/`.
  case invalidAttachmentKey
}

/// Byte storage keyed by account name, within one Keychain service.
///
/// Implementations are synchronous and thread-safe; callers may use them from any isolation domain.
/// Every method maps a failure to `StoreError.keychain(OSStatus)`. A missing item is never an error.
protocol SecureStore: Sendable {
  /// The stored bytes for `account`, or `nil` when no item exists.
  func read(account: String) throws(StoreError) -> Data?
  /// Creates or replaces the item for `account`.
  func write(_ data: Data, account: String) throws(StoreError)
  /// Deletes the item for `account`. Deleting an absent item succeeds.
  func delete(account: String) throws(StoreError)
  /// Every account name in the service that starts with `prefix` (unordered).
  func accounts(withPrefix prefix: String) throws(StoreError) -> [String]
}

#if DEBUG
/// A `SecureStore` fake for tests and in-memory stores. Lock-protected dictionary.
/// `@unchecked Sendable` is sound: every stored property is guarded by `lock`.
final class InMemorySecureStore: SecureStore, @unchecked Sendable {
  private let lock = NSLock()
  private var items: [String: Data]
  /// Statuses to fail the next calls with, consumed in order, per operation (failure injection).
  private var failures: [Operation: [OSStatus]] = [:]

  /// The operations failure injection can target.
  enum Operation: Hashable, Sendable { case read, write, delete, accounts }

  init(items: [String: Data] = [:]) {
    self.items = items
  }

  /// Makes the next call of `operation` throw `StoreError.keychain(status)`.
  func failNext(_ operation: Operation, with status: OSStatus) {
    lock.withLock { failures[operation, default: []].append(status) }
  }

  /// A copy of every item, for assertions.
  func snapshot() -> [String: Data] {
    lock.withLock { items }
  }

  func read(account: String) throws(StoreError) -> Data? {
    try locked(.read) { $0[account] }
  }

  func write(_ data: Data, account: String) throws(StoreError) {
    try locked(.write) { $0[account] = data }
  }

  func delete(account: String) throws(StoreError) {
    try locked(.delete) { $0[account] = nil }
  }

  func accounts(withPrefix prefix: String) throws(StoreError) -> [String] {
    try locked(.accounts) { $0.keys.filter { $0.hasPrefix(prefix) } }
  }

  /// Runs `body` under the lock unless a failure is queued for `operation`.
  private func locked<T>(_ operation: Operation, _ body: (inout [String: Data]) -> T) throws(StoreError) -> T {
    let outcome: Result<T, StoreError> = lock.withLock {
      if var queued = failures[operation], !queued.isEmpty {
        let status = queued.removeFirst()
        failures[operation] = queued
        return .failure(.keychain(status))
      }
      return .success(body(&items))
    }
    return try outcome.get()
  }
}
#endif
