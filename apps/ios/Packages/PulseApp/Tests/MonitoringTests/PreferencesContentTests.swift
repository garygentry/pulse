import Foundation
import MonitoringCore
import Testing
@testable import Monitoring

/// Every stored preference value has exactly the documented JSON shape and holds no alert, label or target-name
/// content.
@MainActor
@Suite("Preferences content")
struct PreferencesContentTests {
  @Test("The overview value is exactly {formatVersion, groupBy, sortBy} with sorted keys")
  func overviewShape() throws {
    try TestDefaults.with { store in
      let preferences = ViewPreferences(defaults: store.defaults)
      preferences.overview = .defaults
      let data = try #require(store.defaults.data(forKey: ViewPreferences.overviewKey))
      #expect(String(decoding: data, as: UTF8.self) == #"{"formatVersion":1,"groupBy":"class","sortBy":"status"}"#)

      for group in GroupMode.allCases {
        for sort in SortMode.allCases {
          preferences.overview = .init(formatVersion: 3, groupBy: group, sortBy: sort)
          let stored = try #require(store.defaults.data(forKey: ViewPreferences.overviewKey))
          let object = try #require(try JSONSerialization.jsonObject(with: stored) as? [String: Any])
          #expect(Set(object.keys) == ["formatVersion", "groupBy", "sortBy"])
          #expect(object["formatVersion"] as? Int == 1)
          #expect(object["groupBy"] as? String == group.rawValue)
          #expect(object["sortBy"] as? String == sort.rawValue)
        }
      }
    }
  }

  @Test("The collapsed value is a sorted, unique JSON array of group ids only")
  func collapsedShape() throws {
    try TestDefaults.with { store in
      let preferences = ViewPreferences(defaults: store.defaults)
      preferences.setCollapsed(["status:critical", "class:linux"], for: Fixtures.aID)
      let data = try #require(store.defaults.data(forKey: ViewPreferences.collapsedKey(Fixtures.aID)))
      #expect(String(decoding: data, as: UTF8.self) == #"["class:linux","status:critical"]"#)

      let ids: Set<String> = ["name:host:web10", "name:host:web2", "status:ok", "class:managed-linux",
                              "class:probe-only"]
      preferences.setCollapsed(ids, for: Fixtures.aID)
      let stored = try #require(store.defaults.data(forKey: ViewPreferences.collapsedKey(Fixtures.aID)))
      let array = try #require(try JSONSerialization.jsonObject(with: stored) as? [Any])
      let strings = array.compactMap { $0 as? String }
      #expect(strings.count == array.count)
      #expect(strings == strings.sorted())
      #expect(Set(strings).count == strings.count)
      #expect(Set(strings) == ids)
      #expect(strings.allSatisfy { id in ["class:", "status:", "name:"].contains { id.hasPrefix($0) } })
    }
  }

  @Test("Nothing but the two documented keys is written")
  func onlyDocumentedKeys() throws {
    try TestDefaults.with { store in
      let preferences = ViewPreferences(defaults: store.defaults)
      preferences.overview = .init(formatVersion: 1, groupBy: .status, sortBy: .name)
      preferences.setCollapsed(["status:ok"], for: Fixtures.aID)
      preferences.reconcile(server: Fixtures.aID, existing: ["status:ok"])
      let domain = try #require(store.defaults.persistentDomain(forName: store.suiteName))
      #expect(Set(domain.keys) == [ViewPreferences.overviewKey, ViewPreferences.collapsedKey(Fixtures.aID)])
      #expect(domain.values.allSatisfy { $0 is Data })
    }
  }
}
