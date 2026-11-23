import Foundation
import PulseKit

/// Findings filter. Empty sets mean no filter on that axis.
public struct FindingsFilter: Sendable, Hashable {
  /// Selected finding severities.
  public var severities: Set<FindingSeverity>
  /// Raw codes, so unknown codes can be filtered too.
  public var codes: Set<String>

  public init(severities: Set<FindingSeverity> = [], codes: Set<String> = []) {
    self.severities = severities
    self.codes = codes
  }

  /// No filter.
  public static let none = FindingsFilter()
  /// `severities.count + codes.count`.
  public var activeCount: Int { severities.count + codes.count }
}

/// A finding's stable row identity.
public struct FindingID: Sendable, Hashable {
  /// The finding's raw `code`.
  public let code: String
  /// The finding's `file`.
  public let file: String
  /// The finding's `path`.
  public let path: String

  public init(code: String, file: String, path: String) {
    self.code = code
    self.file = file
    self.path = path
  }
}

/// What the Findings tab renders.
public struct FindingsModelValue: Sendable, Equatable {
  /// The findings part; an absent value is `.unavailable`.
  public let part: PartState
  /// After the filter, most severe first, wire order kept within a severity. `nil` when absent.
  public let rows: [Finding]?
  /// The count before the filter.
  public let totalCount: Int
  /// Distinct raw codes over the unfiltered findings, first-seen order.
  public let codes: [String]
  /// The findings list reached the contract cap.
  public let mayBeIncomplete: Bool
}

/// The Findings tab model.
public enum FindingsModel {
  public static func make(_ payload: EstatePayload, filter: FindingsFilter) -> FindingsModelValue {
    let section = payload.findings
    let part = CoverageModel.part(section.availability, hasValue: section.value != nil)
    guard let findings = section.value?.findings else {
      return FindingsModelValue(part: part, rows: nil, totalCount: 0, codes: [], mayBeIncomplete: false)
    }
    let rows = ordered(findings).filter { matches($0, filter) }
    return FindingsModelValue(
      part: part, rows: rows, totalCount: findings.count, codes: distinctCodes(findings),
      mayBeIncomplete: ListCompleteness.mayBeIncomplete(count: findings.count, cap: ContractLimits.findings))
  }

  /// Error 0, warning 1, info 2; an unknown severity uses the contract fallback `.info` (rank 2).
  public static func rank(_ severity: OpenEnum<FindingSeverity>) -> Int {
    switch severity.resolved {
    case .error: 0
    case .warning: 1
    case .info: 2
    }
  }

  /// Every non-empty axis must match (OR within an axis): the resolved severity and the raw code.
  public static func matches(_ finding: Finding, _ filter: FindingsFilter) -> Bool {
    (filter.severities.isEmpty || filter.severities.contains(finding.severity.resolved))
      && (filter.codes.isEmpty || filter.codes.contains(finding.code.rawValue))
  }

  /// `"<file> · <path>"`, or `file` alone when `path` is empty.
  public static func location(_ finding: Finding) -> String {
    finding.path.isEmpty ? finding.file : "\(finding.file) · \(finding.path)"
  }

  /// The row identity.
  public static func id(_ finding: Finding) -> FindingID {
    FindingID(code: finding.code.rawValue, file: finding.file, path: finding.path)
  }

  // MARK: Internal

  /// Most severe first; a stable sort keyed on the wire index.
  static func ordered(_ findings: [Finding]) -> [Finding] {
    findings.enumerated()
      .map { (rank: rank($0.element.severity), index: $0.offset, finding: $0.element) }
      .sorted { $0.rank != $1.rank ? $0.rank < $1.rank : $0.index < $1.index }
      .map(\.finding)
  }

  static func distinctCodes(_ findings: [Finding]) -> [String] {
    var seen: Set<String> = []
    var out: [String] = []
    for finding in findings where seen.insert(finding.code.rawValue).inserted {
      out.append(finding.code.rawValue)
    }
    return out
  }
}
