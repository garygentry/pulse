import Foundation
import Security

/// The production `SecureStore`: one generic-password item per account in service `"<bundleID>.servers"`.
///
/// Items are `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` and never synchronisable, so they survive app and
/// device restarts but are never restored to another device or synced to iCloud Keychain. The access group is the
/// app's default; no `kSecAttrAccessGroup` is set, and no app group is used.
struct KeychainSecureStore: SecureStore {
  /// `kSecAttrService` for every item.
  let service: String
  /// The Security calls; the system functions except in query-shape tests.
  let api: KeychainAPI

  /// `"\(Bundle.main.bundleIdentifier ?? "pulse").servers"`.
  static var defaultService: String { "\(Bundle.main.bundleIdentifier ?? "pulse").servers" }

  init(service: String = KeychainSecureStore.defaultService, api: KeychainAPI = .system) {
    self.service = service
    self.api = api
  }

  func read(account: String) throws(StoreError) -> Data? {
    var query = base(account)
    query[kSecReturnData] = true
    query[kSecMatchLimit] = kSecMatchLimitOne
    var out: CFTypeRef?
    let status = api.copyMatching(query as CFDictionary, &out)
    switch status {
    case errSecSuccess:
      guard let data = out as? Data else { throw .keychain(errSecDecode) }
      return data
    case errSecItemNotFound:
      return nil
    default:
      throw .keychain(status)
    }
  }

  func write(_ data: Data, account: String) throws(StoreError) {
    if try update(data, account: account) { return }
    var query = base(account)
    query[kSecValueData] = data
    query[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    let status = api.add(query as CFDictionary)
    switch status {
    case errSecSuccess:
      return
    case errSecDuplicateItem:
      // A concurrent add won; replace its value once.
      if try update(data, account: account) { return }
      throw .keychain(errSecItemNotFound)
    default:
      throw .keychain(status)
    }
  }

  func delete(account: String) throws(StoreError) {
    let status = api.delete(base(account) as CFDictionary)
    switch status {
    case errSecSuccess, errSecItemNotFound:
      return
    default:
      throw .keychain(status)
    }
  }

  func accounts(withPrefix prefix: String) throws(StoreError) -> [String] {
    let query: [CFString: Any] = [
      kSecClass: kSecClassGenericPassword,
      kSecAttrService: service,
      kSecAttrSynchronizable: kCFBooleanFalse as Any,
      kSecReturnAttributes: true,
      kSecMatchLimit: kSecMatchLimitAll,
    ]
    var out: CFTypeRef?
    let status = api.copyMatching(query as CFDictionary, &out)
    switch status {
    case errSecSuccess:
      let items = (out as? [[CFString: Any]]) ?? []
      return items.compactMap { $0[kSecAttrAccount] as? String }.filter { $0.hasPrefix(prefix) }
    case errSecItemNotFound:
      return []
    default:
      throw .keychain(status)
    }
  }

  /// The identity dictionary shared by every per-item call.
  private func base(_ account: String) -> [CFString: Any] {
    [
      kSecClass: kSecClassGenericPassword,
      kSecAttrService: service,
      kSecAttrAccount: account,
      kSecAttrSynchronizable: kCFBooleanFalse as Any,
    ]
  }

  /// Updates an existing item, rewriting its accessibility so items from older builds migrate.
  /// Returns `false` when no item exists.
  private func update(_ data: Data, account: String) throws(StoreError) -> Bool {
    let attrs: [CFString: Any] = [
      kSecValueData: data,
      kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    let status = api.update(base(account) as CFDictionary, attrs as CFDictionary)
    switch status {
    case errSecSuccess:
      return true
    case errSecItemNotFound:
      return false
    default:
      throw .keychain(status)
    }
  }
}

/// The four Security calls `KeychainSecureStore` makes, as values so their queries can be inspected.
struct KeychainAPI: Sendable {
  /// `SecItemCopyMatching`.
  var copyMatching: @Sendable (CFDictionary, UnsafeMutablePointer<CFTypeRef?>) -> OSStatus
  /// `SecItemAdd` with no result.
  var add: @Sendable (CFDictionary) -> OSStatus
  /// `SecItemUpdate`.
  var update: @Sendable (CFDictionary, CFDictionary) -> OSStatus
  /// `SecItemDelete`.
  var delete: @Sendable (CFDictionary) -> OSStatus

  /// The system Keychain.
  static let system = KeychainAPI(
    copyMatching: { SecItemCopyMatching($0, $1) },
    add: { SecItemAdd($0, nil) },
    update: { SecItemUpdate($0, $1) },
    delete: { SecItemDelete($0) }
  )
}
