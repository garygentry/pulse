import Foundation
import PulseKit
@testable import ConnectionStore

/// Builders for saved-server records.
enum RecordFixtures {
  /// A deterministic id whose last group is `n`.
  static func id(_ n: Int) -> ServerID {
    ServerID(String(format: "00000000-0000-4000-8000-%012ld", n))!
  }

  /// A server at `https://<host>` named after its host.
  static func server(_ n: Int, host: String? = nil) -> SavedServer {
    let host = host ?? "pulse\(n).example.com"
    return SavedServer(id: id(n), baseURL: URL(string: "https://\(host)")!, nickname: host, lastHandshake: nil)
  }

  /// A record with the given servers, active id and recency.
  static func record(_ servers: [SavedServer], active: ServerID?, recency: [ServerID]) -> ServerListRecord {
    ServerListRecord(formatVersion: 1, servers: servers, activeID: active, recency: recency)
  }

  /// Every list invariant holds.
  static func satisfiesInvariants(_ r: ServerListRecord) -> Bool {
    let ids = r.servers.map(\.id)
    let addresses = r.servers.map(\.baseURL.absoluteString)
    return Set(ids).count == ids.count
      && Set(addresses).count == addresses.count
      && r.recency.count == ids.count && Set(r.recency) == Set(ids)
      && (r.servers.isEmpty ? r.activeID == nil : r.activeID.map(ids.contains) == true)
  }
}
