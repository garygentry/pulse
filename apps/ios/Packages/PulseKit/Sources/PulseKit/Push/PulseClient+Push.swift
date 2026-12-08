import Foundation

extension PulseClient {
  /// `POST /api/push/pairings/redeem`.
  ///
  /// One attempt; no retry, no cache; `Timing.pushWriteTimeout`. Call it on a client made for the push server, never
  /// on the active client. The caller discards the token whatever the outcome.
  ///
  /// - Returns: The validated credential and device id.
  /// - Throws: `PulseError`:
  ///   - `.server(403, PAIRING_REFUSED)`, `(409, DEVICE_CAP_REACHED)`, `(429, RATE_LIMITED)`, `(503, PUSH_UNAVAILABLE)`,
  ///     `(405, METHOD_NOT_ALLOWED)`, `(400|413|500, …)`;
  ///   - `.timeout` (distinct from `.unreachable`), `.unreachable`, `.certificateUntrusted`, `.nonPulse`
  ///     (redirect, HTML, envelope-less 401/403);
  ///   - `.decoding` when the 201 body does not decode, or its `credential`/`deviceId` fails its pattern (the
  ///     diagnostics name no field);
  ///   - `.cancelled`.
  public func redeemPairing(_ request: PairingRedeemRequest) async throws(PulseError) -> PairingRedemption {
    let endpoint = Endpoint.pairingRedeem(body: try loggedBody(request, operation: .pairingRedeem))
    let response = try await perform(endpoint, as: PairingRedeemResponse.self).value
    guard let redemption = PairingRedemption(validating: response) else {
      let error = PulseError.decoding(DecodingDiagnostics(operation: .pairingRedeem, codingPath: "",
                                                          kind: "patternMismatch"))
      log(error, operation: .pairingRedeem)
      throw error
    }
    return redemption
  }

  /// `PUT /api/push/device` with `Authorization: Bearer <credential>` exactly once.
  ///
  /// - Returns: The decoded 200 body. An unknown `environment` decodes as `.unknown` and is not an error.
  /// - Throws: `.server(401, UNAUTHORIZED)` (revoked, when the body is an envelope), `.server(405|400|413|500|503, …)`,
  ///   `.nonPulse(.unauthorized)` (401 without an envelope), `.timeout`, `.unreachable`, `.certificateUntrusted`,
  ///   `.decoding`, `.cancelled`.
  public func putDevice(_ request: DeviceRegistrationRequest, credential: DeviceCredential)
    async throws(PulseError) -> DeviceRegistrationResponse {
    let endpoint = Endpoint.deviceRegister(body: try loggedBody(request, operation: .deviceRegister),
                                           credential: credential)
    return try await perform(endpoint, as: DeviceRegistrationResponse.self).value
  }

  /// `DELETE /api/push/device`. Succeeds only on 204.
  ///
  /// - Throws: As `putDevice`, except there is no `.decoding`. Any other 2xx is `.nonPulse(.notJSON)`.
  public func deleteDevice(credential: DeviceCredential) async throws(PulseError) {
    try await performNoContent(.deviceRemove(credential: credential))
  }

  /// The encoded body, or the synthesised 413 when encoding fails (unreachable for validated requests).
  private func body(_ request: some Encodable & Sendable) throws(PulseError) -> Data {
    guard let data = PushRequestEncoding.encode(request) else { throw Self.oversizedBodyError }
    return data
  }

  /// `body(_:)`, logging a thrown error once.
  private func loggedBody(_ request: some Encodable & Sendable, operation: ContractOperation)
    throws(PulseError) -> Data {
    do throws(PulseError) {
      return try body(request)
    } catch {
      log(error, operation: operation)
      throw error
    }
  }
}
