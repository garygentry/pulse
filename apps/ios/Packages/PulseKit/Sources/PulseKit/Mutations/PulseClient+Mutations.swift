import Foundation

extension PulseClient {
  /// `POST /api/mutations/acks`: acknowledges the alert `fingerprint`, with an optional operator note.
  ///
  /// One attempt; no retry and no cache. The caller owns `key` and reuses it to retry the same operator action. An
  /// `Idempotency-Replayed: true` answer is a normal success.
  ///
  /// - Throws: `PulseError`:
  ///   - `.server(400, INVALID_REQUEST, reason: "invalid-body")`, synthesised without sending, when `fingerprint`
  ///     is not a wire id;
  ///   - `.server(status, code, …, reason:)` for a refusal (`MutationRefusalReason(error)` reads the reason);
  ///   - `.nonPulse(.unauthorized)` for a 401/403 without an envelope;
  ///   - `.decoding` when the body does not decode or its `outcome` is not `succeeded`;
  ///   - `.timeout`, `.unreachable`, `.certificateUntrusted`, `.cancelled`.
  public func acknowledge(fingerprint: String, note: String?, key: IdempotencyKey, credential: DeviceCredential,
                          timeout: Duration) async throws(PulseError) -> SetAckResult {
    guard MutationLimits.isWireID(fingerprint) else { throw rejectInvalidInput(.acknowledge) }
    let body = try requestBody(SetAckBody(fingerprint: fingerprint, note: note), operation: .acknowledge)
    return try await mutate(.acknowledge, body: body, key: key, credential: credential, timeout: timeout,
                            as: SetAckResult.self)
  }

  /// `POST /api/mutations/acks/remove`: removes the acknowledgement of `fingerprint`. Throws as `acknowledge`.
  public func removeAcknowledgement(fingerprint: String, key: IdempotencyKey, credential: DeviceCredential,
                                    timeout: Duration) async throws(PulseError) -> RemoveAckResult {
    guard MutationLimits.isWireID(fingerprint) else { throw rejectInvalidInput(.removeAcknowledgement) }
    let body = try requestBody(RemoveAckBody(fingerprint: fingerprint), operation: .removeAcknowledgement)
    return try await mutate(.removeAcknowledgement, body: body, key: key, credential: credential, timeout: timeout,
                            as: RemoveAckResult.self)
  }

  /// `POST /api/mutations/silences`: creates a silence. Success is a 201. Throws as `acknowledge`; a body over
  /// `MutationLimits.bodyBytes` throws the synthesised 413 `reason: "body-too-large"` without sending.
  public func createSilence(_ body: CreateSilenceBody, key: IdempotencyKey, credential: DeviceCredential,
                            timeout: Duration) async throws(PulseError) -> CreateSilenceResult {
    guard MutationLimits.isWireID(body.fingerprint) else { throw rejectInvalidInput(.createSilence) }
    let data = try requestBody(body, operation: .createSilence)
    return try await mutate(.createSilence, body: data, key: key, credential: credential, timeout: timeout,
                            as: CreateSilenceResult.self)
  }

  /// `POST /api/mutations/silences/expire`: expires the silence `id`, with an optional rationale. Throws as
  /// `acknowledge`.
  public func expireSilence(id: String, rationale: String?, key: IdempotencyKey, credential: DeviceCredential,
                            timeout: Duration) async throws(PulseError) -> ExpireSilenceResult {
    guard MutationLimits.isWireID(id) else { throw rejectInvalidInput(.expireSilence) }
    let body = try requestBody(ExpireSilenceBody(silenceId: id, rationale: rationale), operation: .expireSilence)
    return try await mutate(.expireSilence, body: body, key: key, credential: credential, timeout: timeout,
                            as: ExpireSilenceResult.self)
  }

  /// Sends one mutation and unwraps its `MutationSuccess`. An `outcome` other than `succeeded` is `.decoding`
  /// (`codingPath: "outcome"`, `kind: "unexpectedOutcome"`), logged once here; `perform` logs every other error.
  private func mutate<R: Codable & Sendable & Equatable>(
    _ operation: ContractOperation, body: Data, key: IdempotencyKey, credential: DeviceCredential,
    timeout: Duration, as _: R.Type
  ) async throws(PulseError) -> R {
    let endpoint = Endpoint.mutation(operation, body: body, key: key, credential: credential, timeout: timeout)
    let success = try await perform(endpoint, as: MutationSuccess<R>.self).value
    guard success.outcome == "succeeded" else {
      let error = PulseError.decoding(DecodingDiagnostics(operation: operation, codingPath: "outcome",
                                                          kind: "unexpectedOutcome"))
      log(error, operation: operation)
      throw error
    }
    return success.result
  }
}
