import AppShell
import Charts
import MonitoringCore
import PulseKit
import SwiftUI

/// One history chart: header, range picker, plot, readout and failure states. Used by target detail and alert
/// detail. Data is prepared once per applied payload, off the main actor; a late preparation for an older payload is
/// discarded.
public struct HistoryChart: View {
  private let loader: HistoryLoader
  private let clock: EstateClock
  private let alertKey: AlertLaneKey?
  /// 0-based position among charts of the same query on the screen, when more than one is shown.
  private var position: Int?

  @State private var preparation = ChartPreparation()
  @State private var selectedDate: Date?
  @ScaledMetric(relativeTo: .body) private var scaledPlotHeight: CGFloat = 160
  @Environment(\.dynamicTypeSize) private var typeSize

  /// - Parameters:
  ///   - loader: the session's loader for this chart (`MonitoringSession.history(_:)`).
  ///   - clock: the estate clock for axes and readouts.
  ///   - alertKey: alert detail only. With a key, alert intervals are reduced to the alert's own lanes, and "No
  ///     firing history in the last <range>" shows when none match.
  public init(loader: HistoryLoader, clock: EstateClock, alertKey: AlertLaneKey? = nil) {
    self.loader = loader
    self.clock = clock
    self.alertKey = alertKey
  }

  /// The same chart with a position suffix on its identifiers (`chart.<query>.<n>`).
  func chartPosition(_ position: Int?) -> HistoryChart {
    var copy = self
    copy.position = position
    return copy
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      header
      ChartRangePicker(offered: loader.spec.offeredRanges, selection: rangeBinding,
                       shown: loader.data?.reportedRange, identifier: "\(root).range")
      content
    }
    .onAppear { loader.appear() }
    .onDisappear { loader.disappear() }
    .task(id: loader.data) {
      // New data starts without a selection, so the readout returns to the latest value.
      selectedDate = nil
      await prepare()
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier(root)
  }

  // MARK: Derived values

  /// `chart.<query>[.<n>]`.
  private var root: String { Self.identifierRoot(for: loader.spec, position: position) }
  private var title: String { String(localized: MonitoringStrings.chartTitle(loader.spec.source)) }
  private var plotHeight: CGFloat { min(scaledPlotHeight, 320) }
  private var rangeBinding: Binding<RangeID?> {
    let loader = loader
    return Binding(get: { loader.range ?? loader.spec.defaultRange }, set: { loader.range = $0 })
  }

  /// The identifier root: the query raw value, `alerts` or `checks`, plus `.<n>` when a position is given. Never
  /// contains a drilldown id or endpoint.
  static func identifierRoot(for spec: ChartSpec, position: Int?) -> String {
    let query = switch spec.source {
    case .target(_, let query): query.rawValue
    case .estate(let query): query.rawValue
    case .alerts: "alerts"
    case .checks: "checks"
    }
    return position.map { "chart.\(query).\($0)" } ?? "chart.\(query)"
  }

  private func prepare() async {
    let key = alertKey
    let label = title
    let loader = loader
    await preparation.prepare(loader.data, current: { loader.data }) { input in
      await Task.detached(priority: .userInitiated) { PreparedChart(input, alertKey: key, fallbackLabel: label) }
        .value
    }
  }

  // MARK: Header

  private var header: some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(verbatim: title).font(.headline).accessibilityAddTraits(.isHeader)
        Spacer(minLength: 0)
        if loader.phase == .loading, loader.data != nil {
          ProgressView()
            .controlSize(.small)
            .accessibilityLabel(Text(MonitoringStrings.chartRefreshing))
            .accessibilityIdentifier("\(root).refreshing")
        }
      }
      if let unit = loader.data?.metricUnit {
        Text(MonitoringStrings.chartUnit(unit)).font(.footnote).foregroundStyle(Tone.supportingText)
      }
      if let data = loader.data, data.isStale {
        AdaptiveStack {
          StatusLabel(StatusTables.availability(.known(.stale)))
          if let fetchedAt = data.fetchedAt {
            Text(MonitoringStrings.chartDataAsOf(PartMarker.lastGoodText(fetchedAt, clock: clock)))
              .font(.footnote)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("\(root).stale")
      }
    }
  }

  // MARK: Content

  @ViewBuilder private var content: some View {
    switch loader.phase {
    case .failed(let failure):
      ChartFailureView(failure: failure, loader: loader, title: title, identifierRoot: root, height: plotHeight)
    case .omitted:
      EmptyView()
    case .idle, .loading, .loaded:
      if let prepared = preparation.prepared, loader.data != nil {
        plotArea(prepared)
      } else {
        ProgressView()
          .frame(maxWidth: .infinity, minHeight: plotHeight)
          .accessibilityLabel(Text(MonitoringStrings.chartLoading))
      }
    }
  }

  @ViewBuilder private func plotArea(_ prepared: PreparedChart) -> some View {
    if !prepared.hasData {
      Text(emptyText(prepared))
        .font(.subheadline)
        .foregroundStyle(Tone.supportingText)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, minHeight: plotHeight)
        .accessibilityIdentifier("\(root).empty")
    } else if typeSize.isAccessibilitySize {
      VStack(alignment: .leading, spacing: 8) {
        plot(prepared)
        readout(prepared)
      }
    } else {
      plot(prepared)
        .overlay(alignment: readoutAlignment(prepared)) {
          readout(prepared)
            .padding(6)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
            .padding(4)
        }
    }
  }

  /// The scrub selection. Swift Charts clears it when the finger lifts; the last scrubbed point is kept instead, so
  /// the readout stays legible once the finger no longer covers the plot. New data clears it.
  private var stickySelection: Binding<Date?> {
    Binding(get: { selectedDate }, set: { date in if let date { selectedDate = date } })
  }

  private func emptyText(_ prepared: PreparedChart) -> LocalizedStringResource {
    guard prepared.noMatchingLane else { return MonitoringStrings.chartNoData }
    let range = prepared.range ?? loader.effectiveRange ?? .h24
    return MonitoringStrings.chartNoFiringHistory(String(localized: MonitoringStrings.chartRangeSpoken(range)))
  }

  /// The readout flips away from the selection: trailing when the selection is in the left half.
  private func readoutAlignment(_ prepared: PreparedChart) -> Alignment {
    guard let selectedDate else { return .topLeading }
    let middle = prepared.window.start.addingTimeInterval(prepared.window.duration / 2)
    return selectedDate < middle ? .topTrailing : .topLeading
  }

  private func readout(_ prepared: PreparedChart) -> some View {
    Text(verbatim: Self.readoutText(prepared, selectedDate: selectedDate, clock: clock))
      .font(.footnote)
      .fixedSize(horizontal: false, vertical: true)
      .accessibilityIdentifier("\(root).readout")
  }

  // MARK: Plot

  private func plot(_ prepared: PreparedChart) -> some View {
    marks(prepared)
      .chartXScale(domain: prepared.window.start...prepared.window.end)
      .chartXAxis {
        AxisMarks(values: .automatic(desiredCount: 4)) { value in
          AxisGridLine()
          AxisValueLabel {
            if let date = value.as(Date.self) {
              Text(verbatim: Self.axisLabel(date, clock: clock, window: prepared.window))
            }
          }
        }
      }
      .chartXSelection(value: stickySelection)
      .frame(height: plotHeight)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text(verbatim: title))
      .accessibilityValue(Text(verbatim: accessibilityValue(prepared)))
      .accessibilityAdjustableAction { direction in
        switch direction {
        case .increment: step(+1, prepared)
        case .decrement: step(-1, prepared)
        @unknown default: break
        }
      }
      .accessibilityChartDescriptor(HistoryChartDescriptor(prepared: prepared, clock: clock, title: title,
                                                           unit: unitName(prepared)))
      .accessibilityIdentifier("\(root).plot")
  }

  @ViewBuilder private func marks(_ prepared: PreparedChart) -> some View {
    switch prepared.kind {
    case .series, .endpoint: seriesMarks(prepared)
    case .state: stateMarks(prepared)
    case .intervals: intervalMarks(prepared)
    }
  }

  private func seriesMarks(_ prepared: PreparedChart) -> some View {
    let selected = Self.selectedPoint(prepared, at: selectedDate)
    let unit = prepared.unit
    return Chart {
      ForEach(prepared.incidents, id: \.self) { incident in
        RectangleMark(xStart: .value("Start", incident.start), xEnd: .value("End", incident.end))
          .foregroundStyle(StatusTables.targetStatus(.known(.critical)).tone.background)
      }
      ForEach(prepared.data?.segments ?? []) { segment in
        if segment.points.count == 1, let point = segment.points.first {
          PointMark(x: .value("Time", point.t), y: .value("Value", point.v))
            .foregroundStyle(by: .value("Series", segment.label))
            .symbol(by: .value("Series", segment.label))
        } else {
          ForEach(Array(segment.points.enumerated()), id: \.offset) { _, point in
            LineMark(x: .value("Time", point.t), y: .value("Value", point.v),
                     series: .value("Segment", segment.id))
              .foregroundStyle(by: .value("Series", segment.label))
              .symbol(by: .value("Series", segment.label))
              .interpolationMethod(.linear)
          }
        }
      }
      ForEach(prepared.failedChecks, id: \.self) { time in
        PointMark(x: .value("Time", time), y: .value("Value", 0))
          .symbol(.cross)
          .foregroundStyle(StatusTables.targetStatus(.known(StatusTables.checkResult(false))).tone.foreground)
      }
      if let selected {
        RuleMark(x: .value("Selected", selected.t)).foregroundStyle(Color.primary)
      }
    }
    .chartForegroundStyleScale(range: ChartPalette.series)
    .chartYAxis {
      AxisMarks(values: .automatic(desiredCount: 4)) { value in
        AxisGridLine()
        AxisValueLabel {
          if let number = value.as(Double.self) { Text(verbatim: ChartSeries.formatValue(number, unit: unit)) }
        }
      }
    }
  }

  private func stateMarks(_ prepared: PreparedChart) -> some View {
    let bands = Array((prepared.data?.bands ?? []).enumerated())
    return Chart {
      ForEach(bands, id: \.offset) { _, band in
        // Down bands are drawn shorter, so the state is not shown by colour alone.
        RectangleMark(xStart: .value("Start", band.interval.start), xEnd: .value("End", band.interval.end),
                      yStart: .value("Low", 0.0), yEnd: .value("High", band.isProblem ? 0.4 : 1.0))
          .foregroundStyle(StatusTables.targetStatus(.known(band.isProblem ? .critical : .ok)).tone.background)
      }
      if let selectedDate {
        RuleMark(x: .value("Selected", selectedDate)).foregroundStyle(Color.primary)
      }
    }
    .chartYScale(domain: 0.0...1.0)
    .chartYAxis(.hidden)
  }

  private func intervalMarks(_ prepared: PreparedChart) -> some View {
    let rows = Double(max(prepared.rowCount, 1))
    return Chart {
      ForEach(prepared.intervals) { item in
        let presentation = StatusTables.interval(state: item.state,
                                                 severity: StatusTables.alertSeverityKey(item.severity))
        RectangleMark(xStart: .value("Start", item.interval.start), xEnd: .value("End", item.interval.end),
                      yStart: .value("Row", Double(item.row) + 0.1), yEnd: .value("Row", Double(item.row) + 0.9))
          .foregroundStyle(presentation.tone.background)
      }
      if let selectedDate {
        RuleMark(x: .value("Selected", selectedDate)).foregroundStyle(Color.primary)
      }
    }
    .chartYScale(domain: 0.0...rows)
    .chartYAxis(.hidden)
    .chartLegend(.hidden)
  }

  // MARK: Accessibility

  private func accessibilityValue(_ prepared: PreparedChart) -> String {
    guard selectedDate != nil else { return ChartDescriptorText.summary(prepared, clock: clock) }
    return Self.readoutText(prepared, selectedDate: selectedDate, clock: clock)
  }

  /// Steps the selection through the prepared times; the sighted cursor follows.
  private func step(_ delta: Int, _ prepared: PreparedChart) {
    let steps = prepared.steps
    guard !steps.isEmpty else { return }
    let current = selectedDate.flatMap { date in steps.lastIndex { $0 <= date } }
    let next = current.map { $0 + delta } ?? (delta > 0 ? 0 : steps.count - 1)
    selectedDate = steps[min(max(next, 0), steps.count - 1)]
  }

  private func unitName(_ prepared: PreparedChart) -> String {
    prepared.unit.known.map { String(localized: MonitoringStrings.chartUnit($0)) } ?? ""
  }

  // MARK: Pure helpers

  /// The snapped point for a value chart: the nearest real point within the payload's snap distance.
  static func selectedPoint(_ prepared: PreparedChart, at date: Date?) -> (t: Date, v: Double)? {
    guard let date, let segments = prepared.data?.segments else { return nil }
    return ChartSeries.nearest(segments, to: date, maxDistance: prepared.maxSnap)
  }

  /// "<value> at <time>" (one line per series), "Latest: …" with no selection, "<state> at <time>" for a state
  /// chart and "<state> from <start> to <end>" for an interval chart.
  static func readoutText(_ prepared: PreparedChart, selectedDate: Date?, clock: EstateClock) -> String {
    let unit = prepared.unit
    switch prepared.kind {
    case .series, .endpoint:
      guard let point = selectedPoint(prepared, at: selectedDate) else {
        return String(localized: MonitoringStrings.chartLatest(
          ChartSeries.formatValue(prepared.summary.latest ?? .nan, unit: unit)))
      }
      let time = PartMarker.lastGoodText(point.t, clock: clock)
      let segments = prepared.data?.segments ?? []
      var lines: [(label: String, value: Double)] = []
      for segment in segments {
        guard !lines.contains(where: { $0.label == segment.label }),
              let match = segment.points.first(where: { $0.t == point.t }) else { continue }
        lines.append((segment.label, match.v))
      }
      if lines.count <= 1 {
        return String(localized: MonitoringStrings.chartReadout(ChartSeries.formatValue(point.v, unit: unit), time))
      }
      return lines.map { line in
        "\(line.label): " + String(localized: MonitoringStrings.chartReadout(
          ChartSeries.formatValue(line.value, unit: unit), time))
      }.joined(separator: "\n")
    case .state:
      let bands = prepared.data?.bands ?? []
      guard let selectedDate, let band = bands.first(where: { $0.interval.contains(selectedDate) }) else {
        guard let last = bands.last else { return "" }
        return String(localized: MonitoringStrings.chartLatest(stateWord(last)))
      }
      return String(localized: MonitoringStrings.chartReadout(stateWord(band),
                                                             PartMarker.lastGoodText(selectedDate, clock: clock)))
    case .intervals:
      let items = prepared.intervals
      let chosen = selectedDate.flatMap { date in items.first { $0.interval.contains(date) } } ?? items.last
      guard let item = chosen else { return "" }
      return String(localized: MonitoringStrings.chartIntervalReadout(
        "\(item.rowLabel) \(ChartDescriptorText.stateWord(item))",
        PartMarker.lastGoodText(item.interval.start, clock: clock),
        PartMarker.lastGoodText(item.interval.end, clock: clock)))
    }
  }

  private static func stateWord(_ band: StateBand) -> String {
    String(localized: band.isProblem ? MonitoringStrings.chartStateDown : MonitoringStrings.chartStateLive)
  }

  /// An axis label in estate time: `HH:mm` for windows up to a day, else `MMM d`.
  static func axisLabel(_ date: Date, clock: EstateClock, window: DateInterval) -> String {
    let zone = TimeZone(identifier: clock.zoneIdentifier) ?? .gmt
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    let locale = Locale(identifier: "en_US_POSIX")
    if window.duration > 86_400 {
      let style = Date.VerbatimFormatStyle(format: "\(month: .abbreviated) \(day: .defaultDigits)", locale: locale,
                                           timeZone: zone, calendar: calendar)
      return style.format(date)
    }
    let style = Date.VerbatimFormatStyle(
      format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
      locale: locale, timeZone: zone, calendar: calendar)
    return style.format(date)
  }
}
