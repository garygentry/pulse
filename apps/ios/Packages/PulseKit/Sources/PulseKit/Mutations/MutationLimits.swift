/// Mirrors `CONTRACT_LIMITS.mutation`.
public enum MutationLimits {
  /// Max request body of every mutation POST, in bytes.
  public static let bodyBytes = 16_384
  /// Ack note, Unicode code points after trim.
  public static let noteMaxChars = 280
  /// Silence rationale lower bound, code points after trim.
  public static let rationaleMinChars = 10
  /// Silence rationale upper bound, code points after trim.
  public static let rationaleMaxChars = 500
  /// Prefix the server adds to every Alertmanager silence comment.
  public static let silenceCommentPrefix = "[pulse] "
  /// UTF-8 bytes of prefix + trimmed rationale.
  public static let silenceCommentMaxBytes = 512
  /// Fewest matchers per silence.
  public static let matchersMin = 1
  /// Most matchers per silence.
  public static let matchersMax = 24
  /// Matcher name bound, UTF-8 bytes.
  public static let matcherNameMaxBytes = 128
  /// Matcher value bound, UTF-8 bytes.
  public static let matcherValueMaxBytes = 256
  /// Label-name grammar.
  public static let labelNamePattern = "^[A-Za-z_][A-Za-z0-9_]*$"
  /// Fingerprint and silence id bound, UTF-8 bytes.
  public static let idMaxBytes = 128
  /// Max silence duration from the request's time (7 days).
  public static let silenceMaxDuration: Duration = .seconds(604_800)
  /// `Idempotency-Key` grammar.
  public static let idempotencyKeyPattern = "^[A-Za-z0-9_-]{8,128}$"
}

extension MutationLimits {
  /// Floor for a per-request timeout handed to URLSession. Client-only; not a contract value.
  public static let minimumRequestTimeout: Duration = .milliseconds(100)

  /// `^[A-Za-z0-9_-]{8,128}$`, as a computed `Regex` (`Regex` is not `Sendable`, as in `PushLimits`).
  public static var idempotencyKeyRegex: Regex<Substring> { #/^[A-Za-z0-9_-]{8,128}$/# }
  /// `^[A-Za-z_][A-Za-z0-9_]*$`.
  public static var labelNameRegex: Regex<Substring> { #/^[A-Za-z_][A-Za-z0-9_]*$/# }

  /// Whole-string match of `idempotencyKeyRegex`. The only holder of the key grammar.
  public static func isIdempotencyKey(_ s: String) -> Bool { s.wholeMatch(of: idempotencyKeyRegex) != nil }

  /// Whole-string match of `labelNameRegex`.
  public static func isLabelName(_ s: String) -> Bool { s.wholeMatch(of: labelNameRegex) != nil }

  /// Non-empty, at most `idMaxBytes` UTF-8 bytes, no Unicode control scalar. The fingerprint and silence id rule.
  public static func isWireID(_ s: String) -> Bool {
    let n = s.utf8.count
    return n >= 1 && n <= idMaxBytes && !s.unicodeScalars.contains { $0.properties.generalCategory == .control }
  }
}
