import Foundation
import PulseKit

/// The only way a credential reaches a screen: its display text, never any other field.
public enum CredentialText {
  /// `ref.display` verbatim; `nil` when there is no credential (show the "none" copy).
  public static func display(_ ref: CredentialRef?) -> String? {
    ref?.display
  }
}
