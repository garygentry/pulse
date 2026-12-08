import Foundation
@testable import PulseKit

/// Placeholder device credentials of the right shape (43 base64url characters). Invented values, never real.
enum TestCredential {
  /// 43 × `A`.
  static let a = DeviceCredential(validating: String(repeating: "A", count: 43))!
  /// 42 × `B` + `C`.
  static let b = DeviceCredential(validating: String(repeating: "B", count: 42) + "C")!
}
