import Foundation

/// Refuses every HTTP redirect, so a 3xx completes the task with the 3xx response itself and the classifier maps it
/// to `.nonPulse(.redirect(status:))`.
///
/// Implements **only** the redirection callback. It implements no authentication-challenge method, so URLSession
/// applies default handling: system trust evaluation, no bypass.
/// Stateless, so `Sendable`; one shared instance is passed as the task delegate of every request.
final class RedirectRefuser: NSObject, URLSessionTaskDelegate, Sendable {
  /// The shared instance.
  static let shared = RedirectRefuser()

  /// Returns `nil`: do not follow.
  func urlSession(_ session: URLSession, task: URLSessionTask,
                  willPerformHTTPRedirection response: HTTPURLResponse,
                  newRequest request: URLRequest) async -> URLRequest? {
    nil
  }
}
