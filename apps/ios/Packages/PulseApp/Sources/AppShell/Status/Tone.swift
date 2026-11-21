/// The web UI's six tones. Every status in the app is shown in one of them.
public enum Tone: String, CaseIterable, Sendable, Hashable, Codable {
  case ok, warn, danger, info, pending, neutral
}
