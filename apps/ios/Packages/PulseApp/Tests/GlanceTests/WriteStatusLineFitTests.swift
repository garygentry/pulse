import MonitoringCore
import StatusUI
import SwiftUI
import Testing
import UIKit
@testable import Glance

/// Protects: a date in a write's result line is never broken between two digits, at any text size, on a 375-point
/// wide iPhone. Not covered: narrower screens, and where the rest of the sentence wraps.
@MainActor
@Suite("A date in a write line stays whole")
struct WriteStatusLineFitTests {
  /// 375 points less detail's side margins.
  private static let width: CGFloat = 375 - 32

  private func height(_ view: some View, _ size: DynamicTypeSize, width: CGFloat) -> CGFloat {
    let host = UIHostingController(rootView: view.environment(\.dynamicTypeSize, size))
    host.safeAreaRegions = []
    return host.sizeThatFits(in: CGSize(width: width, height: 5000)).height
  }

  @Test(arguments: DynamicTypeSize.allCases)
  func dateIsOneLine(_ size: DynamicTypeSize) throws {
    // The widest digits a date can have.
    let date = try #require(EstateClock.utc.format(Date(timeIntervalSince1970: 1_798_675_200)).split(separator: " ").first)
    let line = WriteStatusLine(line: WriteOutcomeText.Line(text: String(date), tone: .ok, symbol: "checkmark.circle"))
    #expect(height(line, size, width: Self.width) <= height(line, size, width: 5000) + 0.5)
    if size == .accessibility5 {
      let outlined = StatusLabel(StatusPresentation(tone: .ok, label: GlanceStrings.writeLine(String(date)),
                                                    symbol: "checkmark.circle"))
      #expect(height(outlined, size, width: Self.width) > height(outlined, size, width: 5000) + 5,
              "the check cannot fail")
    }
  }
}
