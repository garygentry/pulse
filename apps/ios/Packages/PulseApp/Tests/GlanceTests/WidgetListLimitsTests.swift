import Foundation
import GlanceCore
import SwiftUI
import Testing
import WidgetKit
@testable import GlanceWidgetsUI

@Suite("Widget list limits per family and text size")
struct WidgetListLimitsTests {
  @Test("Families map to GlanceCore list families")
  func familyMapping() {
    #expect(WidgetListLimits.listFamily(.systemMedium) == .medium)
    #expect(WidgetListLimits.listFamily(.systemLarge) == .large)
    for family in [WidgetFamily.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline] {
      #expect(WidgetListLimits.listFamily(family) == nil)
      #expect(WidgetListLimits.rows(for: family, dynamicTypeSize: .large) == 0)
    }
  }

  @Test("Every Dynamic Type size maps to the same GlanceCore text size step")
  func textSizeMapping() {
    #expect(DynamicTypeSize.allCases.count == WidgetTextSize.allCases.count)
    for (size, expected) in zip(DynamicTypeSize.allCases, WidgetTextSize.allCases) {
      #expect(WidgetListLimits.textSize(size) == expected, "\(size)")
    }
  }

  @Test("Rows follow GlanceCore's table for each family and size")
  func rowsUseCoreTable() {
    for size in DynamicTypeSize.allCases {
      let text = WidgetListLimits.textSize(size)
      #expect(WidgetListLimits.rows(for: .systemMedium, dynamicTypeSize: size)
                == WidgetAlertList.limit(for: .medium, textSize: text))
      #expect(WidgetListLimits.rows(for: .systemLarge, dynamicTypeSize: size)
                == WidgetAlertList.limit(for: .large, textSize: text))
    }
    #expect(WidgetListLimits.rows(for: .systemMedium, dynamicTypeSize: .large) == WidgetListLimits.medium)
    #expect(WidgetListLimits.rows(for: .systemLarge, dynamicTypeSize: .large) == WidgetListLimits.large)
  }

  @Test("+N more equals total minus shown", arguments: [0, 3, 8, 50])
  func moreCount(total: Int) {
    let overview = WidgetUIFixtures.overview(alerts: total)
    for family in [WidgetFamily.systemMedium, .systemLarge] {
      for size in [DynamicTypeSize.large, .xxxLarge, .accessibility5] {
        let limit = WidgetListLimits.rows(for: family, dynamicTypeSize: size)
        let list = WidgetAlertList.rows(overview, limit: limit)
        #expect(list.rows.count == min(total, limit))
        #expect(list.moreCount == total - list.rows.count)
        let line = WidgetListLimits.moreLine(for: list)
        if list.moreCount > 0 {
          #expect(line.map { String(localized: $0) } == "+\(total - list.rows.count) more")
        } else {
          #expect(line == nil)
        }
      }
    }
  }
}
