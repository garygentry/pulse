import Foundation
import OSLog
import PulseKit

/// Called before a saved server is removed.
///
/// - Removal awaits all participants for at most `Timing.removalCleanup`, then proceeds; stragglers are cancelled
///   and not awaited.
/// - Must not call `ConnectionStore` or `ServerRegistry` mutations from inside this method: that would wait behind
///   the removal itself in the FIFO mutation lane until the deadline.
/// - Non-throwing: a participant handles and logs its own errors.
public protocol ServerRemovalParticipant: Sendable {
  /// Clean up anything this feature holds for `server` (for example, unregister a push device).
  func prepareForRemoval(of server: ServerID) async
}

/// Namespaced per-server secure storage for later features.
///
/// Items are Keychain generic passwords, ThisDeviceOnly, never synchronised. Account name:
/// `attachments/<ServerID>/<namespace>/<key>`. All attachments of a server are deleted on removal.
///
/// Calls are synchronous and do not go through the mutation lane, so they may be used from any isolation, including
/// from inside `ServerRemovalParticipant.prepareForRemoval(of:)`. Attachments are not checked against the saved list;
/// a value written for an id that is not saved is deleted by the next launch's orphan sweep. Values are opaque bytes:
/// a feature that stores a secret is responsible for never logging it.
public struct ServerAttachmentStore: Sendable {
  /// The same store (same Keychain service) as the saved list.
  let secureStore: any SecureStore

  /// Longest namespace or key, in UTF-8 bytes.
  static let maxComponentBytes = 128

  /// Created only inside this module.
  init(secureStore: any SecureStore) {
    self.secureStore = secureStore
  }

  /// Stores `data`, replacing any existing value. Throws `StoreError.invalidAttachmentKey` or `.keychain`.
  public func set(_ data: Data, for key: String, namespace: String, server: ServerID) throws(StoreError) {
    try secureStore.write(data, account: Self.account(key: key, namespace: namespace, server: server))
  }

  /// Reads a value, or `nil` when absent.
  public func get(_ key: String, namespace: String, server: ServerID) throws(StoreError) -> Data? {
    try secureStore.read(account: Self.account(key: key, namespace: namespace, server: server))
  }

  /// Removes a value; removing an absent value succeeds.
  public func remove(_ key: String, namespace: String, server: ServerID) throws(StoreError) {
    try secureStore.delete(account: Self.account(key: key, namespace: namespace, server: server))
  }

  /// `"attachments/<server>/<namespace>/<key>"` (`server` is the id's `uuidString`).
  /// Throws `.invalidAttachmentKey` if `namespace` or `key` is empty, contains `/`, or is longer than 128 UTF-8 bytes.
  static func account(key: String, namespace: String, server: ServerID) throws(StoreError) -> String {
    guard isValidComponent(namespace), isValidComponent(key) else { throw .invalidAttachmentKey }
    return "\(prefix(for: server))\(namespace)/\(key)"
  }

  /// The prefix for every attachment of `server`: `"attachments/<server>/"`.
  static func prefix(for server: ServerID) -> String {
    "\(ServerListRecord.attachmentPrefix)\(server)/"
  }

  /// Deletes every attachment of `server`. Continues past individual failures and returns how many failed.
  func removeAll(for server: ServerID, logger: Logger = .pulse(.store)) -> Int {
    let accounts: [String]
    do {
      accounts = try secureStore.accounts(withPrefix: Self.prefix(for: server))
    } catch {
      Self.logFailure(error, logger: logger)
      return 1
    }
    var failures = 0
    for account in accounts {
      do {
        try secureStore.delete(account: account)
      } catch {
        failures += 1
        Self.logFailure(error, logger: logger)
      }
    }
    return failures
  }

  private static func isValidComponent(_ value: String) -> Bool {
    !value.isEmpty && !value.contains("/") && value.utf8.count <= maxComponentBytes
  }

  /// Logs a failed delete without the key or the value.
  private static func logFailure(_ error: StoreError, logger: Logger) {
    let status: String
    if case .keychain(let s) = error { status = String(s) } else { status = "none" }
    logger.error("store.attachment-error op=remove osStatus=\(status, privacy: .public)")
  }
}
