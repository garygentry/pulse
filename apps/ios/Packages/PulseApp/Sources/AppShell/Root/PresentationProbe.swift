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

  /// A check of whether what is on top now is still presented, to the end of its dismissal animation. Something
  /// presented later does not count, so a closing dialog is told apart from a sheet or alert that follows it.
  /// With nothing presented now (the dialog may not be up yet), the check is `isPresenting()`.
  static func watchTop() -> @MainActor () -> Bool {
    var top: [UIViewController] = []
    var visited: Set<ObjectIdentifier> = []
    for scene in UIApplication.shared.connectedScenes {
      for window in (scene as? UIWindowScene)?.windows ?? [] {
        if let root = window.rootViewController { collectTop(under: root, into: &top, visited: &visited) }
      }
    }
    guard !top.isEmpty else { return { isPresenting() } }
    let watched = top.map(Watched.init)
    return { watched.contains { $0.controller?.presentingViewController != nil } }
  }

  /// The presented controllers under `controller` that present nothing themselves.
  private static func collectTop(under controller: UIViewController, into top: inout [UIViewController],
                                 visited: inout Set<ObjectIdentifier>) {
    guard visited.insert(ObjectIdentifier(controller)).inserted else { return }
    if let presented = controller.presentedViewController {
      if presented.presentedViewController == nil, !top.contains(where: { $0 === presented }) { top.append(presented) }
      collectTop(under: presented, into: &top, visited: &visited)
    }
    for child in controller.children { collectTop(under: child, into: &top, visited: &visited) }
  }

  private struct Watched {
    weak var controller: UIViewController?
  }
}
