import * as ipaddr from "ipaddr.js";

/** RFC 2606 second-level example domains; the name itself and every subdomain pass. */
export const RESERVED_EXAMPLE_DOMAINS: readonly string[] = ["example.com", "example.net", "example.org"];
/** RFC 2606 / RFC 6761 reserved TLDs; any name whose last label is one of these passes. */
export const RESERVED_TLDS: readonly string[] = ["example", "test", "invalid", "localhost"];
/** IPv4 allowlist: RFC 5737 documentation, loopback (RFC 1122), and the non-routable "this network" block. */
export const ALLOWED_IPV4_CIDRS: readonly string[] = ["192.0.2.0/24", "198.51.100.0/24", "203.0.113.0/24", "127.0.0.0/8", "0.0.0.0/8"];
/** IPv6 allowlist: RFC 3849 documentation, loopback and unspecified (RFC 4291). */
export const ALLOWED_IPV6_CIDRS: readonly string[] = ["2001:db8::/32", "::1/128", "::/128"];

type Cidr = [ipaddr.IPv4 | ipaddr.IPv6, number];

// Parsed once at module load. A parse failure here is a programming error and throws at import time.
const IPV4_RANGES: readonly Cidr[] = ALLOWED_IPV4_CIDRS.map((cidr) => ipaddr.parseCIDR(cidr));
const IPV6_RANGES: readonly Cidr[] = ALLOWED_IPV6_CIDRS.map((cidr) => ipaddr.parseCIDR(cidr));
/**
 * IPv6 prefixes whose last 32 bits carry an IPv4 address: IPv4-compatible (`::a.b.c.d`, RFC 4291) and the NAT64
 * well-known prefix (`64:ff9b::a.b.c.d`, RFC 6052). IPv4-mapped (`::ffff:a.b.c.d`) is handled by ipaddr.js.
 */
export const IPV4_EMBEDDING_IPV6_CIDRS: readonly string[] = ["::/96", "64:ff9b::/96"];
const EMBEDDING_RANGES: readonly Cidr[] = IPV4_EMBEDDING_IPV6_CIDRS.map((cidr) => ipaddr.parseCIDR(cidr));

/** The IPv4 address an IPv4-mapped, IPv4-compatible or NAT64 IPv6 address carries, else null. */
function embeddedIpv4(addr: ipaddr.IPv6): ipaddr.IPv4 | null {
  if (addr.isIPv4MappedAddress()) return addr.toIPv4Address();
  if (!EMBEDDING_RANGES.some((range) => addr.match(range))) return null;
  return new ipaddr.IPv4(addr.toByteArray().slice(12));
}

/**
 * True when a hostname (any case, optional trailing dot) is allowlisted: `localhost`, an example domain or a
 * subdomain of one, or any name under a reserved TLD. Well-known public hosts are checked separately (tlds.ts).
 */
export function isAllowedHostname(name: string): boolean {
  let lower = name.toLowerCase();
  if (lower.endsWith(".")) lower = lower.slice(0, -1);
  if (lower === "" || lower.startsWith(".") || lower.endsWith(".")) return false;
  if (RESERVED_EXAMPLE_DOMAINS.some((domain) => lower === domain || lower.endsWith(`.${domain}`))) return true;
  const lastLabel = lower.slice(lower.lastIndexOf(".") + 1);
  return RESERVED_TLDS.includes(lastLabel);
}

/**
 * True when a parsed address is in an allowlisted range. An IPv6 address that embeds an IPv4 address
 * (IPv4-mapped `::ffff:a.b.c.d`, IPv4-compatible `::a.b.c.d`, NAT64 `64:ff9b::a.b.c.d`) is allowed when it
 * matches the IPv6 table or its embedded address matches the IPv4 table. The range tables are split by kind
 * because `match()` throws on a kind mismatch.
 */
export function isAllowedIp(addr: ipaddr.IPv4 | ipaddr.IPv6): boolean {
  if (addr.kind() === "ipv4") return IPV4_RANGES.some((range) => addr.match(range));
  const v6 = addr as ipaddr.IPv6;
  if (IPV6_RANGES.some((range) => v6.match(range))) return true;
  const v4 = embeddedIpv4(v6);
  return v4 !== null && IPV4_RANGES.some((range) => v4.match(range));
}
