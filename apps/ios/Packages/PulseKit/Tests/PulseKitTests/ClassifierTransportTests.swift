import Foundation
import Testing
@testable import PulseKit

@Suite("Classifier: transport errors (rows 1–4b)")
struct ClassifierTransportTests {
  struct Case: CustomStringConvertible, Sendable {
    let code: URLError.Code
    let expected: PulseError
    var description: String { "URLError \(code.rawValue) → \(expected.logName)" }
  }

  static func classify(_ code: URLError.Code, cancelled: Bool = false) -> PulseError {
    Classifier.classify(transportError: URLError(code), taskIsCancelled: cancelled)
  }

  // Row 1
  @Test("Row 1: a cancelled task, CancellationError or URLError.cancelled is cancelled")
  func row1Cancelled() {
    #expect(Self.classify(.cancelled) == .cancelled)
    #expect(Classifier.classify(transportError: CancellationError(), taskIsCancelled: false) == .cancelled)
    for code in [URLError.Code.timedOut, .serverCertificateUntrusted, .cannotFindHost, .badServerResponse,
                 .unknown] {
      #expect(Self.classify(code, cancelled: true) == .cancelled, "taskIsCancelled wins over \(code.rawValue)")
    }
    struct Other: Error {}
    #expect(Classifier.classify(transportError: Other(), taskIsCancelled: true) == .cancelled)
  }

  // Row 2
  @Test("Row 2: timedOut is timeout")
  func row2Timeout() {
    #expect(Self.classify(.timedOut) == .timeout)
  }

  // Row 3
  static let tlsCodes: [URLError.Code] = [
    .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot,
    .serverCertificateNotYetValid, .secureConnectionFailed, .clientCertificateRequired,
  ]

  @Test("Row 3: every TLS trust code is certificateUntrusted", arguments: tlsCodes)
  func row3CertificateUntrusted(_ code: URLError.Code) {
    #expect(Self.classify(code) == .certificateUntrusted)
  }

  // Row 4
  static let unreachableCases: [Case] = [
    Case(code: .cannotFindHost, expected: .unreachable(.dns)),
    Case(code: .dnsLookupFailed, expected: .unreachable(.dns)),
    Case(code: .cannotConnectToHost, expected: .unreachable(.refused)),
    Case(code: .networkConnectionLost, expected: .unreachable(.lost)),
    Case(code: .notConnectedToInternet, expected: .unreachable(.offline)),
    Case(code: .internationalRoamingOff, expected: .unreachable(.offline)),
    Case(code: .dataNotAllowed, expected: .unreachable(.offline)),
  ]

  @Test("Row 4: DNS, connect, lost and offline codes are unreachable with their cause", arguments: unreachableCases)
  func row4Unreachable(_ c: Case) {
    #expect(Self.classify(c.code) == c.expected)
  }

  @Test("Row 4: a refused connection with an unreachable-host POSIX cause is noRoute")
  func row4ConnectCause() {
    func connectError(posix: Int32) -> URLError {
      URLError(.cannotConnectToHost, userInfo: [
        NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(posix)),
      ])
    }
    #expect(Classifier.classify(transportError: connectError(posix: EHOSTUNREACH), taskIsCancelled: false)
            == .unreachable(.noRoute))
    #expect(Classifier.classify(transportError: connectError(posix: ENETUNREACH), taskIsCancelled: false)
            == .unreachable(.noRoute))
    #expect(Classifier.classify(transportError: connectError(posix: ECONNREFUSED), taskIsCancelled: false)
            == .unreachable(.refused))
    let stream = URLError(.cannotConnectToHost, userInfo: [
      "_kCFStreamErrorDomainKey": 1, "_kCFStreamErrorCodeKey": Int(EHOSTUNREACH),
    ])
    #expect(Classifier.connectFailureCause(stream) == .noRoute)
    #expect(Classifier.connectFailureCause(URLError(.cannotConnectToHost)) == .refused)
  }

  // Row 4a
  static let malformedCodes: [URLError.Code] = [
    .badServerResponse, .cannotParseResponse, .cannotDecodeRawData, .cannotDecodeContentData,
    .dataLengthExceedsMaximum,
  ]

  @Test("Row 4a: malformed-HTTP codes are not a Pulse response", arguments: malformedCodes)
  func row4aMalformed(_ code: URLError.Code) {
    #expect(Self.classify(code) == .nonPulse(.notJSON(contentType: nil)))
  }

  // Row 4b
  @Test("Row 4b: any other URLError or error type is unreachable(lost)",
        arguments: [URLError.Code.appTransportSecurityRequiresSecureConnection, .resourceUnavailable, .unknown,
                    .badURL, .unsupportedURL])
  func row4bOther(_ code: URLError.Code) {
    #expect(Self.classify(code) == .unreachable(.lost))
  }

  @Test("Row 4b: a non-URLError is unreachable(lost)")
  func row4bNonURLError() {
    struct Other: Error {}
    #expect(Classifier.classify(transportError: Other(), taskIsCancelled: false) == .unreachable(.lost))
    #expect(Classifier.classify(transportError: NSError(domain: "x", code: 1), taskIsCancelled: false)
            == .unreachable(.lost))
  }
}
