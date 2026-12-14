// apps/web/src/server/mutations/scope.ts — the single TS copy of the default silence scope.
// The iOS app's `SilenceScope.default` is parity-tested against a fixture generated from this function, so keep it
// deterministic and change both sides together.
import { CONTRACT_LIMITS } from "@pulse/web-data/contract";
import type { SilenceMatcherInput } from "@pulse/web-data/wire";

const ALERTNAME = "alertname";
const UTF8 = new TextEncoder();
const LABEL_NAME_RE = new RegExp(CONTRACT_LIMITS.mutation.labelNamePattern);
/** An unpaired UTF-16 surrogate (the same test push/payload.ts uses; the ES2022 lib lacks `isWellFormed`). */
const LONE_SURROGATE = /[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]/;

/**
 * Default silence scope for an alert's labels.
 * - non-empty `host` → [alertname, host] + service when non-empty (mirrors candidateFromAlertLabels in
 *   packages/web-data/src/cycle/target-match.ts);
 * - otherwise every own label, alertname first, then names by JS code-unit `<` (the web dialog's defaultMatchers
 *   order, apps/web/src/client/mutations/matchers.ts);
 * - exact-match; first `CONTRACT_LIMITS.mutation.matchersMax` entries.
 * Does NOT filter matchers that break a bound (callers check with {@link scopeWithinBounds}). Pure; never throws for
 * a plain record. The result and each matcher are frozen.
 * @returns null when there is no non-empty own `alertname`.
 */
export function defaultSilenceScope(labels: Readonly<Record<string, string>>): readonly SilenceMatcherInput[] | null {
  const own = (k: string): string | undefined => (Object.hasOwn(labels, k) ? labels[k] : undefined);
  const alertname = own(ALERTNAME);
  if (alertname === undefined || alertname === "") return null;
  const host = own("host");
  if (host !== undefined && host !== "") {
    const out: SilenceMatcherInput[] = [{ name: ALERTNAME, value: alertname }, { name: "host", value: host }];
    const service = own("service");
    if (service !== undefined && service !== "") out.push({ name: "service", value: service });
    return Object.freeze(out.map((m) => Object.freeze(m)));
  }
  const rest = Object.keys(labels)
    .filter((k) => k !== ALERTNAME)
    .sort((a, b) => (a < b ? -1 : a > b ? 1 : 0));
  return Object.freeze(
    [{ name: ALERTNAME, value: alertname }, ...rest.map((name) => ({ name, value: labels[name] ?? "" }))]
      .slice(0, CONTRACT_LIMITS.mutation.matchersMax)
      .map((m) => Object.freeze(m)),
  );
}

function wellFormed(s: string): boolean {
  return !LONE_SURROGATE.test(s);
}

/**
 * True when the scope would pass the server's silence matcher validation (handlers/silences.ts):
 * 1..matchersMax matchers; every name matches the label-name grammar and is ≤ matcherNameMaxBytes UTF-8 bytes;
 * every value is 1..matcherValueMaxBytes UTF-8 bytes; every string is well-formed UTF-16; names are unique; and
 * `alertname` is present. Pure; never throws.
 */
export function scopeWithinBounds(scope: readonly SilenceMatcherInput[]): boolean {
  const { matchersMin, matchersMax, matcherNameMaxBytes, matcherValueMaxBytes } = CONTRACT_LIMITS.mutation;
  if (scope.length < matchersMin || scope.length > matchersMax) return false;
  const names = new Set<string>();
  for (const { name, value } of scope) {
    if (typeof name !== "string" || typeof value !== "string") return false;
    if (!wellFormed(name) || !wellFormed(value)) return false;
    if (!LABEL_NAME_RE.test(name) || UTF8.encode(name).length > matcherNameMaxBytes) return false;
    const valueBytes = UTF8.encode(value).length;
    if (valueBytes < 1 || valueBytes > matcherValueMaxBytes) return false;
    if (names.has(name)) return false;
    names.add(name);
  }
  return names.has(ALERTNAME);
}
