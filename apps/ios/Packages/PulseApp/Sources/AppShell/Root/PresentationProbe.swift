import UIKit

/// Whether UIKit has anything presented (a sheet, alert, dialog or popover), from the start of its presentation to the
/// end of its dismissal animation. SwiftUI reports neither end for alerts and confirmation dialogs.
@MainActor
enum PresentationProbe {
  static func isPresenting() -> Bool {
    UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap(\.windows)
      .contains { $0.rootViewController.map(isPresenting) ?? false }
  }

  /// A child can present by itself, which its ancestors do not report.
  static func isPresenting(_ controller: UIViewController) -> Bool {
    controller.presentedViewController != nil || controller.children.contains(where: isPresenting)
  }
}
