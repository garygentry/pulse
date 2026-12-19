import Foundation

/// StatusUI's resource bundle, for code and for tests (`@testable import StatusUI`).
enum StatusUIResources {
  /// `Bundle.module` of StatusUI: the tone colour assets, the status-table strings and the web pin.
  static var bundle: Bundle { .module }
  /// Bundle description for `LocalizedStringResource`s that cross module boundaries.
  static var strings: LocalizedStringResource.BundleDescription { .atURL(Bundle.module.bundleURL) }
  /// The generated pin of the web status maps, read only by `StatusTableParityTests`.
  static var webStatusTablesURL: URL? { Bundle.module.url(forResource: "web-status-tables", withExtension: "json") }
}
