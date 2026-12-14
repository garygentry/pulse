// Shared helpers for the phone-write fixture groups: the typical request body of each of the four operations, and
// `mutationBody`, which checks a real dispatcher response against the mutation status/code policy and turns it into
// a deterministic fixture body.

import {
  ERROR_MESSAGES,
  type CreateSilenceBody,
  type ExpireSilenceBody,
  type MutationReason,
  type RemoveAckBody,
  type SetAckBody,
} from "@pulse/web-data/wire";

import { FAILED_POLICY, REFUSAL_POLICY, type ReasonPolicy } from "../../../src/server/mutations/refusal.js";
import { ContractToolError } from "../errors.js";
import { FIXTURE_REQUEST_ID, FIXTURE_SILENCE_ID, responseBody } from "../stub-context.js";
import { at, PLACEHOLDER } from "./common.js";
import { FINGERPRINT } from "./push-common.js";

/** The four phone write paths. */
export const MUTATION_PATHS = Object.freeze({
  ack: "/api/mutations/acks",
  removeAck: "/api/mutations/acks/remove",
  silence: "/api/mutations/silences",
  expireSilence: "/api/mutations/silences/expire",
} as const);


/** A rationale of exactly the 10-character minimum. */
export const TYPICAL_RATIONALE = "Example ok";

/** Typical acknowledge body: the stub cycle's firing alert. */
export function typicalAckBody(): SetAckBody {
  return { fingerprint: FINGERPRINT(1) };
}

/** Typical remove-acknowledgement body. */
export function typicalRemoveAckBody(): RemoveAckBody {
  return { fingerprint: FINGERPRINT(1) };
}

/**
 * Typical create-silence body: the default scope of the fixture alert (`alertname`, `host`, `service`), a 10-character
 * rationale and `endsAt` one hour after the fixed epoch. The server checks `endsAt` against its wall clock, so a caller
 * that sends this body to a live runtime passes an `endsAt` in the future of now.
 */
export function typicalSilenceBody(endsAt: string = at(3600)): CreateSilenceBody {
  return {
    fingerprint: FINGERPRINT(1),
    matchers: [
      { name: "alertname", value: "ExampleHostDown" },
      { name: "host", value: PLACEHOLDER.hostName(1) },
      { name: "service", value: "example-service" },
    ],
    endsAt,
    rationale: TYPICAL_RATIONALE,
  };
}

/** Typical expire-silence body: the silence the stub Alertmanager hands out on create. */
export function typicalExpireBody(): ExpireSilenceBody {
  return { silenceId: FIXTURE_SILENCE_ID };
}

/** What a mutation response is expected to be. */
export type MutationExpectation = { readonly reason: MutationReason } | { readonly outcome: "succeeded" };

const UUID_V4 = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;
const ISO_UTC = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{3})?Z$/;

/** The status/code policy row for `reason`: the refusal row first, then the failed row (upstream reasons collapse). */
export function policyFor(reason: MutationReason): ReasonPolicy {
  if (Object.hasOwn(REFUSAL_POLICY, reason)) return REFUSAL_POLICY[reason as keyof typeof REFUSAL_POLICY];
  if (reason === "upstream-timeout") return FAILED_POLICY.upstreamTimeout;
  if (reason.startsWith("upstream-")) return FAILED_POLICY.upstreamOther;
  return FAILED_POLICY[reason as Exclude<keyof typeof FAILED_POLICY, "upstreamTimeout" | "upstreamOther">];
}

function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

/** Check a server request id and return the fixed one in its place. */
function fixedRequestId(value: unknown, subject: string, where: string): string {
  if (typeof value !== "string" || !UUID_V4.test(value)) {
    throw new ContractToolError("SCENARIO_INVALID", subject, `${where} is not a version-4 UUID`);
  }
  return FIXTURE_REQUEST_ID;
}

/**
 * Turn a real mutation response into a deterministic fixture body.
 *
 * Checks the status. For an error, checks `code`, `message` and `details.reason` against the mutation policy and the
 * error catalog. Every request id (the success body's and the error's `details.requestId`) must be a version-4 UUID
 * and is replaced with FIXTURE_REQUEST_ID. A `result.at` (the acknowledge time, taken from the server's wall clock)
 * must be an ISO-8601 UTC instant and is replaced with `at(0)`.
 *
 * @param subject - `<group>/<scenario>`, used in error messages.
 * @throws {ContractToolError} SCENARIO_INVALID when any check fails
 */
export async function mutationBody(
  res: Response,
  status: number,
  expect: MutationExpectation,
  subject: string,
): Promise<unknown> {
  const fail = (reason: string): never => {
    throw new ContractToolError("SCENARIO_INVALID", subject, reason);
  };
  if (res.status !== status) fail(`status ${res.status} != ${status}`);
  const body = await responseBody(res, status);
  if (!isObject(body)) return fail("the body is not a JSON object");

  if ("outcome" in expect) {
    if (status < 200 || status > 299) fail(`a succeeded outcome cannot carry status ${status}`);
    if (body["outcome"] !== "succeeded") fail(`outcome ${String(body["outcome"])} != succeeded`);
    const out: Record<string, unknown> = { ...body, requestId: fixedRequestId(body["requestId"], subject, "requestId") };
    const result = body["result"];
    if (isObject(result) && Object.hasOwn(result, "at")) {
      if (typeof result["at"] !== "string" || !ISO_UTC.test(result["at"])) fail("result.at is not an ISO-8601 UTC instant");
      out["result"] = { ...result, at: at(0) };
    }
    return out;
  }

  const policy = policyFor(expect.reason);
  if (policy.status !== status) fail(`reason ${expect.reason} answers ${policy.status}, not ${status}`);
  if (body["code"] !== policy.code) fail(`code ${String(body["code"])} != ${policy.code}`);
  if (body["message"] !== ERROR_MESSAGES[policy.code]) fail(`message is not the catalog message for ${policy.code}`);
  const details = body["details"];
  if (!isObject(details)) return fail("the error carries no details");
  if (details["reason"] !== expect.reason) fail(`details.reason ${String(details["reason"])} != ${expect.reason}`);
  return {
    ...body,
    details: { ...details, requestId: fixedRequestId(details["requestId"], subject, "details.requestId") },
  };
}
