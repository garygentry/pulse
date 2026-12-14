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
