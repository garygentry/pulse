import Foundation
import Security
@testable import ConnectionStore

/// An in-memory stand-in for the four Security calls, recording every query it receives.
///
/// `@unchecked Sendable` is sound: every stored property is guarded by `lock`.
final class FakeKeychain: @unchecked Sendable {
  enum Op: Hashable { case copyMatching, add, update, delete }

  /// One recorded call: the operation, its query and (for update) the attributes.
  struct Call {
    let op: Op
    let query: NSDictionary
    let attributes: NSDictionary?
  }

  private let lock = NSLock()
  private var items: [String: (data: Data, accessible: String)] = [:]
  private var forced: [Op: [OSStatus]] = [:]
  private var log: [Call] = []
  /// When set, a data read returns a string instead of `Data`.
  private var nonDataReads = false

  /// Makes the next `op` return `status` without touching the items.
  func force(_ op: Op, _ status: OSStatus) { lock.withLock { forced[op, default: []].append(status) } }
  /// Makes data reads return a non-`Data` value.
  func returnNonData() { lock.withLock { nonDataReads = true } }
  /// Every call so far.
  var calls: [Call] { lock.withLock { log } }
  /// The operations so far, in order.
  var ops: [Op] { calls.map(\.op) }
  /// Seeds an item.
  func seed(_ account: String, _ data: Data, accessible: String = "ak") {
    lock.withLock { items[account] = (data, accessible) }
  }
  /// The stored accessibility of `account`.
  func accessible(_ account: String) -> String? { lock.withLock { items[account]?.accessible } }

  var api: KeychainAPI {
    KeychainAPI(
      copyMatching: { [self] q, out in copyMatching(q as NSDictionary, out) },
      add: { [self] q in add(q as NSDictionary) },
      update: { [self] q, a in update(q as NSDictionary, a as NSDictionary) },
      delete: { [self] q in delete(q as NSDictionary) }
    )
  }

  private func takeForced(_ op: Op) -> OSStatus? {
    guard var queue = forced[op], !queue.isEmpty else { return nil }
    let status = queue.removeFirst()
    forced[op] = queue
    return status
  }

  private func copyMatching(_ q: NSDictionary, _ out: UnsafeMutablePointer<CFTypeRef?>) -> OSStatus {
    lock.withLock {
      log.append(Call(op: .copyMatching, query: q, attributes: nil))
      if let status = takeForced(.copyMatching) { return status }
      if let account = q[kSecAttrAccount as String] as? String {
        guard let item = items[account] else { return errSecItemNotFound }
        out.pointee = nonDataReads ? ("text" as CFString) : (item.data as CFData)
        return errSecSuccess
      }
      guard !items.isEmpty else { return errSecItemNotFound }
      let rows: [[String: Any]] = items.keys.map { [kSecAttrAccount as String: $0] }
      out.pointee = rows as CFArray
      return errSecSuccess
    }
  }

  private func add(_ q: NSDictionary) -> OSStatus {
    lock.withLock {
      log.append(Call(op: .add, query: q, attributes: nil))
      if let status = takeForced(.add) { return status }
      let account = q[kSecAttrAccount as String] as! String
      if items[account] != nil { return errSecDuplicateItem }
      items[account] = (q[kSecValueData as String] as! Data, q[kSecAttrAccessible as String] as! String)
      return errSecSuccess
    }
  }

  private func update(_ q: NSDictionary, _ a: NSDictionary) -> OSStatus {
    lock.withLock {
      log.append(Call(op: .update, query: q, attributes: a))
      if let status = takeForced(.update) { return status }
      let account = q[kSecAttrAccount as String] as! String
      guard items[account] != nil else { return errSecItemNotFound }
      items[account] = (a[kSecValueData as String] as! Data, a[kSecAttrAccessible as String] as! String)
      return errSecSuccess
    }
  }

  private func delete(_ q: NSDictionary) -> OSStatus {
    lock.withLock {
      log.append(Call(op: .delete, query: q, attributes: nil))
      if let status = takeForced(.delete) { return status }
      let account = q[kSecAttrAccount as String] as! String
      return items.removeValue(forKey: account) == nil ? errSecItemNotFound : errSecSuccess
    }
  }
}
