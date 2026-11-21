import Foundation

/// A host after WHATWG host parsing.
enum CanonicalHost: Sendable, Hashable {
  /// An ASCII, lower-case domain (after percent-decoding and `DomainToASCII`). May end with ".".
  case domain(String)
  /// An IPv4 address as a 32-bit value.
  case ipv4(UInt32)
  /// An IPv6 address as eight 16-bit pieces.
  case ipv6([UInt16])
  /// A non-special URL's host, kept as written.
  case opaque(String)
  /// An empty host (non-special or `file`).
  case empty

  /// WHATWG host serialisation: domain as is; IPv4 dotted-decimal; IPv6 compressed in brackets.
  var serialised: String {
    switch self {
    case .domain(let d): d
    case .ipv4(let v): HostCanonicaliser.serialiseIPv4(v)
    case .ipv6(let p): "[" + HostCanonicaliser.serialiseIPv6(p) + "]"
    case .opaque(let o): o
    case .empty: ""
    }
  }

  /// The reference's `isLoopbackHost(url.hostname)` for this host.
  var isLoopback: Bool {
    switch self {
    case .domain(let d): HostCanonicaliser.isLoopbackName(d)
    case .ipv4(let v): HostCanonicaliser.isLoopback(ipv4: v)
    case .ipv6(let p): HostCanonicaliser.isLoopback(ipv6: p)
    case .opaque, .empty: false
    }
  }
}

/// WHATWG host parsing and canonicalisation, plus the loopback/unspecified decision.
enum HostCanonicaliser {
  /// WHATWG forbidden host code points: NUL, TAB, LF, CR, space, `#`, `/`, `:`, `<`, `>`, `?`, `@`, `[`, `\`, `]`,
  /// `^`, `|`.
  static func isForbiddenHost(_ c: Unicode.Scalar) -> Bool {
    "\u{0}\t\n\r #/:<>?@[\\]^|".unicodeScalars.contains(c)
  }

  /// Forbidden domain code points: the above plus C0 controls, `%` and DEL.
  static func isForbiddenDomain(_ c: Unicode.Scalar) -> Bool {
    isForbiddenHost(c) || c.value <= 0x1F || c == "%" || c.value == 0x7F
  }

  /// WHATWG host parser for special URLs. nil = failure.
  /// 1. `[`…`]`: IPv6 parser on the inside (no `]` at the end is a failure);
  /// 2. percent-decode; the bytes must be valid UTF-8;
  /// 3. `DomainToASCII.convert`; failure or empty is a failure;
  /// 4. any forbidden domain code point is a failure;
  /// 5. ends in a number: IPv4 parser (its failure is the URL's failure, e.g. `pulse.example.123`);
  /// 6. otherwise the domain.
  static func parseSpecialHost(_ input: Scalars) -> CanonicalHost? {
    if input.first == "[" {
      guard input.count >= 2, input.last == "]" else { return nil }
      return parseIPv6(input.dropFirst().dropLast()).map(CanonicalHost.ipv6)
    }
    guard let domain = String(validating: PercentEncoding.percentDecode(input), as: UTF8.self),
          let ascii = DomainToASCII.convert(domain), !ascii.isEmpty,
          !ascii.unicodeScalars.contains(where: isForbiddenDomain)
    else { return nil }
    if endsInANumber(ascii) { return parseIPv4(ascii).map(CanonicalHost.ipv4) }
    return .domain(ascii)
  }

  /// WHATWG opaque-host parser (non-special URLs): `[`…`]` is IPv6; empty is `.empty`; a forbidden host code point is
  /// a failure; otherwise kept as written.
  static func parseOpaqueHost(_ input: Scalars) -> CanonicalHost? {
    if input.first == "[" {
      guard input.count >= 2, input.last == "]" else { return nil }
      return parseIPv6(input.dropFirst().dropLast()).map(CanonicalHost.ipv6)
    }
    if input.isEmpty { return .empty }
    if input.contains(where: isForbiddenHost) { return nil }
    return .opaque(String(String.UnicodeScalarView(input)))
  }
}

// MARK: - IPv4

extension HostCanonicaliser {
  /// WHATWG "ends in a number": split on "."; drop one trailing empty part (if more than one part); the last part is
  /// all ASCII digits, or parses as an IPv4 number (`0x…` hex, including bare `0x`).
  static func endsInANumber(_ domain: String) -> Bool {
    var parts = domain.split(separator: ".", omittingEmptySubsequences: false)
    if parts.last == "" {
      if parts.count == 1 { return false }
      parts.removeLast()
    }
    guard let last = parts.last, !last.isEmpty else { return false }
    if last.utf8.allSatisfy({ (0x30...0x39).contains($0) }) { return true }
    return parseIPv4Number(last) != nil
  }

  /// WHATWG "IPv4 number parser". Empty is a failure. `0x`/`0X` prefix: radix 16; else a leading `0` with more digits:
  /// radix 8; else 10. Empty after the prefix is 0. A non-digit for the radix is a failure. Values saturate at
  /// `UInt64.max` (any overflowing value is out of range at every position, so saturation cannot change the result).
  static func parseIPv4Number(_ input: Substring) -> UInt64? {
    if input.isEmpty { return nil }
    var digits = input
    var radix: UInt64 = 10
    if digits.count >= 2, digits.hasPrefix("0x") || digits.hasPrefix("0X") {
      digits = digits.dropFirst(2); radix = 16
    } else if digits.count >= 2, digits.hasPrefix("0") {
      digits = digits.dropFirst(); radix = 8
    }
    if digits.isEmpty { return 0 }
    var value: UInt64 = 0
    for scalar in digits.unicodeScalars {
      guard let h = scalar.hexValue else { return nil }
      let d = UInt64(h)
      guard d < radix else { return nil }
      let (m, o1) = value.multipliedReportingOverflow(by: radix)
      let (a, o2) = m.addingReportingOverflow(d)
      value = (o1 || o2) ? .max : a
    }
    return value
  }

  /// WHATWG "IPv4 parser": up to four parts (one trailing empty part dropped). Every part but the last ≤ 255; the last
  /// < 256^(5 − n). Result = last + Σ part[i] × 256^(3 − i).
  static func parseIPv4(_ input: String) -> UInt32? {
    var parts = input.split(separator: ".", omittingEmptySubsequences: false)
    if parts.last == "", parts.count > 1 { parts.removeLast() }
    guard parts.count <= 4 else { return nil }
    var numbers: [UInt64] = []
    for part in parts {
      guard let n = parseIPv4Number(part) else { return nil }
      numbers.append(n)
    }
    guard let last = numbers.last, numbers.dropLast().allSatisfy({ $0 <= 255 }),
          last < (UInt64(1) << (8 * UInt64(5 - numbers.count)))
    else { return nil }
    var ipv4 = last
    for (counter, n) in numbers.dropLast().enumerated() { ipv4 += n << (8 * UInt64(3 - counter)) }
    return UInt32(truncatingIfNeeded: ipv4)   // ≤ 2^32 − 1 by the bounds above
  }

  /// Dotted decimal.
  static func serialiseIPv4(_ v: UInt32) -> String {
    "\(v >> 24).\((v >> 16) & 0xFF).\((v >> 8) & 0xFF).\(v & 0xFF)"
  }
}

// MARK: - IPv6

extension HostCanonicaliser {
  /// The WHATWG IPv6 parser over the text between the brackets. nil = failure. Accepts compression (`::`) once,
  /// 1–4 hex digits per piece, and a trailing dotted-decimal IPv4 (each part 0–255, no leading zeros, exactly four
  /// parts, at most six pieces before it). Zone identifiers fail.
  static func parseIPv6(_ input: Scalars) -> [UInt16]? {
    var address = [UInt16](repeating: 0, count: 8)
    var pieceIndex = 0
    var compress: Int?
    let c = Array(input)
    var p = 0
    func at(_ i: Int) -> Unicode.Scalar? { i < c.count ? c[i] : nil }

    if at(p) == ":" {
      guard at(p + 1) == ":" else { return nil }
      p += 2; pieceIndex += 1; compress = pieceIndex
    }
    while at(p) != nil {
      guard pieceIndex != 8 else { return nil }
      if at(p) == ":" {
        guard compress == nil else { return nil }
        p += 1; pieceIndex += 1; compress = pieceIndex
        continue
      }
      var value: UInt32 = 0
      var length = 0
      while length < 4, let d = at(p)?.hexValue { value = value * 16 + d; p += 1; length += 1 }
      if at(p) == "." {
        guard length != 0 else { return nil }
        p -= length
        guard pieceIndex <= 6 else { return nil }
        var numbersSeen = 0
        while at(p) != nil {
          var ipv4Piece: UInt32?
          if numbersSeen > 0 {
            guard at(p) == ".", numbersSeen < 4 else { return nil }
            p += 1
          }
          guard at(p)?.isASCIIDigit == true else { return nil }
          while let digit = at(p), digit.isASCIIDigit {
            let number = digit.value - 0x30
            if let piece = ipv4Piece {
              guard piece != 0 else { return nil }          // no leading zeros
              ipv4Piece = piece * 10 + number
            } else {
              ipv4Piece = number
            }
            guard (ipv4Piece ?? 0) <= 255 else { return nil }
            p += 1
          }
          address[pieceIndex] = address[pieceIndex] &* 0x100 &+ UInt16(ipv4Piece ?? 0)
          numbersSeen += 1
          if numbersSeen == 2 || numbersSeen == 4 { pieceIndex += 1 }
        }
        guard numbersSeen == 4 else { return nil }
        break
      } else if at(p) == ":" {
        p += 1
        guard at(p) != nil else { return nil }
      } else if at(p) != nil {
        return nil
      }
      address[pieceIndex] = UInt16(value)
      pieceIndex += 1
    }
    if let compress {
      var swaps = pieceIndex - compress
      pieceIndex = 7
      while pieceIndex != 0, swaps > 0 {
        address.swapAt(pieceIndex, compress + swaps - 1)
        pieceIndex -= 1; swaps -= 1
      }
    } else if pieceIndex != 8 {
      return nil
    }
    return address
  }

  /// WHATWG serializer: lower-case hex without leading zeros; the first longest run of two or more zero pieces is
  /// written `::`. IPv4-mapped addresses are not written dotted (`::ffff:7f00:1`).
  static func serialiseIPv6(_ a: [UInt16]) -> String {
    var compress: Int?
    var bestLength = 1
    var i = 0
    while i < 8 {
      guard a[i] == 0 else { i += 1; continue }
      var j = i
      while j < 8, a[j] == 0 { j += 1 }
      if j - i > bestLength { compress = i; bestLength = j - i }
      i = j
    }
    var out = ""
    var ignore0 = false
    for index in 0..<8 {
      if ignore0, a[index] == 0 { continue }
      ignore0 = false
      if compress == index {
        out += index == 0 ? "::" : ":"
        ignore0 = true
        continue
      }
      out += String(a[index], radix: 16)
      if index != 7 { out += ":" }
    }
    return out
  }
}

// MARK: - Domains

/// The part of UTS #46 `ToASCII` (as WHATWG calls it) that ASCII and ordinary Unicode hostnames exercise. Code points
/// UTS #46 maps to nothing or disallows, and the Bidi/joiner checks, are not mirrored; ASCII hostnames are exact.
enum DomainToASCII {
  /// nil = failure.
  /// - All-ASCII input: ASCII lower-case; every label starting `xn--` must be a valid A-label.
  /// - Otherwise: NFKC, map U+3002 to ".", Unicode `lowercased()`, NFC; then per label: ASCII labels as above, others
  ///   become `"xn--" + Punycode.encode(label)`.
  static func convert(_ domain: String) -> String? {
    if domain.unicodeScalars.allSatisfy(\.isASCII) {
      let lower = asciiLowercased(domain.unicodeScalars)
      for label in lower.split(separator: ".", omittingEmptySubsequences: false) where label.hasPrefix("xn--") {
        guard isValidALabel(label) else { return nil }
      }
      return lower
    }
    let nfkc = domain.precomposedStringWithCompatibilityMapping
    let ideographicFullStop: Unicode.Scalar = "\u{3002}"
    let fullStop: Unicode.Scalar = "."
    let dotted = String(String.UnicodeScalarView(nfkc.unicodeScalars.map { $0 == ideographicFullStop ? fullStop : $0 }))
    let mapped = dotted.lowercased().precomposedStringWithCanonicalMapping
    var labels: [String] = []
    for label in mapped.split(separator: ".", omittingEmptySubsequences: false) {
      if label.unicodeScalars.allSatisfy(\.isASCII) {
        if label.hasPrefix("xn--"), !isValidALabel(label) { return nil }
        labels.append(String(label))
      } else {
        guard let encoded = Punycode.encode(label.unicodeScalars.map(\.value)) else { return nil }
        labels.append("xn--" + encoded)
      }
    }
    return labels.joined(separator: ".")
  }

  /// An `xn--` label is valid when its tail decodes, the result is non-empty and contains a non-ASCII scalar, and
  /// re-encoding it gives the same tail.
  static func isValidALabel(_ label: Substring) -> Bool {
    let tail = label.dropFirst(4)
    guard let decoded = Punycode.decode(tail), !decoded.isEmpty, decoded.contains(where: { $0 >= 0x80 }),
          Punycode.encode(decoded) == String(tail) else { return false }
    return true
  }
}

/// RFC 3492 Punycode with the IDNA parameters: base 36, tmin 1, tmax 26, skew 38, damp 700, initial bias 72,
/// initial n 128, delimiter "-". Arithmetic overflow is a failure (nil).
enum Punycode {
  static let base: UInt32 = 36, tMin: UInt32 = 1, tMax: UInt32 = 26, skew: UInt32 = 38, damp: UInt32 = 700

  /// RFC 3492 §6.1 bias adaptation.
  static func adapt(_ delta: UInt32, _ numPoints: UInt32, _ firstTime: Bool) -> UInt32 {
    var delta = firstTime ? delta / damp : delta / 2
    delta += delta / numPoints
    var k: UInt32 = 0
    while delta > ((base - tMin) * tMax) / 2 { delta /= base - tMin; k += base }
    return k + (base - tMin + 1) * delta / (delta + skew)
  }

  static func threshold(_ k: UInt32, _ bias: UInt32) -> UInt32 {
    k <= bias ? tMin : (k >= bias + tMax ? tMax : k - bias)
  }

  /// 0–25 → a–z, 26–35 → 0–9.
  static func digit(_ d: UInt32) -> Character {
    Character(Unicode.Scalar(UInt8(truncatingIfNeeded: d < 26 ? d + 0x61 : d - 26 + 0x30)))
  }

  /// a–z / A–Z → 0–25, 0–9 → 26–35.
  static func digitValue(_ s: Unicode.Scalar) -> UInt32? {
    switch s.value {
    case 0x61...0x7A: s.value - 0x61
    case 0x41...0x5A: s.value - 0x41
    case 0x30...0x39: s.value - 0x30 + 26
    default: nil
    }
  }

  /// RFC 3492 §6.3 encoding of a label's scalar values (lower-case output, no `xn--`).
  static func encode(_ input: [UInt32]) -> String? {
    var n: UInt32 = 128, delta: UInt32 = 0, bias: UInt32 = 72
    var output = String(String.UnicodeScalarView(input.filter { $0 < 0x80 }.compactMap { Unicode.Scalar($0) }))
    let b = UInt32(output.unicodeScalars.count)
    var h = b
    if b > 0 { output.append("-") }
    while h < UInt32(input.count) {
      guard let m = input.filter({ $0 >= n }).min() else { return nil }
      let (step, o1) = (m - n).multipliedReportingOverflow(by: h + 1)
      let (d1, o2) = delta.addingReportingOverflow(step)
      guard !o1, !o2 else { return nil }
      delta = d1; n = m
      for c in input {
        if c < n {
          let (d2, o3) = delta.addingReportingOverflow(1)
          guard !o3 else { return nil }
          delta = d2
        }
        if c == n {
          var q = delta
          var k = base
          while true {
            let t = threshold(k, bias)
            if q < t { break }
            output.append(digit(t + (q - t) % (base - t)))
            q = (q - t) / (base - t)
            k += base
          }
          output.append(digit(q))
          bias = adapt(delta, h + 1, h == b)
          delta = 0
          h += 1
        }
      }
      let (d3, o4) = delta.addingReportingOverflow(1)
      let (n1, o5) = n.addingReportingOverflow(1)
      guard !o4, !o5 else { return nil }
      delta = d3; n = n1
    }
    return output
  }

  /// RFC 3492 §6.2 decoding (input without `xn--`). nil on a bad digit, overflow, a non-basic code point before the
  /// last delimiter, or a result outside Unicode scalar values.
  static func decode(_ input: Substring) -> [UInt32]? {
    let scalars = Array(input.unicodeScalars)
    var output: [UInt32] = []
    var position = 0
    if let lastDelimiter = scalars.lastIndex(of: "-") {
      for s in scalars[..<lastDelimiter] {
        guard s.isASCII else { return nil }
        output.append(s.value)
      }
      position = lastDelimiter + 1
    }
    var n: UInt32 = 128, i: UInt32 = 0, bias: UInt32 = 72
    while position < scalars.count {
      let oldI = i
      var w: UInt32 = 1
      var k = base
      while true {
        guard position < scalars.count, let d = digitValue(scalars[position]) else { return nil }
        position += 1
        let (dw, o1) = d.multipliedReportingOverflow(by: w)
        let (ni, o2) = i.addingReportingOverflow(dw)
        guard !o1, !o2 else { return nil }
        i = ni
        let t = threshold(k, bias)
        if d < t { break }
        let (nw, o3) = w.multipliedReportingOverflow(by: base - t)
        guard !o3 else { return nil }
        w = nw
        let (nk, o4) = k.addingReportingOverflow(base)
        guard !o4 else { return nil }
        k = nk
      }
      let count = UInt32(output.count + 1)
      bias = adapt(i - oldI, count, oldI == 0)
      let (nn, o5) = n.addingReportingOverflow(i / count)
      guard !o5 else { return nil }
      n = nn
      i %= count
      guard Unicode.Scalar(n) != nil else { return nil }   // rejects surrogates and > U+10FFFF
      output.insert(n, at: Int(i))
      i += 1
    }
    return output
  }
}

// MARK: - Loopback

extension HostCanonicaliser {
  /// `localhost` or `*.localhost` after removing one trailing "." (when longer than one character).
  static func isLoopbackName(_ name: String) -> Bool {
    var h = name
    if h.count > 1, h.hasSuffix(".") { h.removeLast() }
    return h == "localhost" || h.hasSuffix(".localhost")
  }

  /// 127.0.0.0/8 (loopback) or 0.0.0.0/8 (unspecified), the two IPv4 ranges the reference refuses.
  static func isLoopback(ipv4 v: UInt32) -> Bool { v >> 24 == 127 || v >> 24 == 0 }

  /// `::` (unspecified), `::1` (loopback), or `::ffff:0:0/96` (IPv4-mapped, unwrapped) whose IPv4 is loopback. Every
  /// other range, including `::a.b.c.d` IPv4-compatible and the NAT64 prefix, is not.
  static func isLoopback(ipv6 a: [UInt16]) -> Bool {
    guard a.count == 8 else { return false }
    if a.allSatisfy({ $0 == 0 }) { return true }
    if a == [0, 0, 0, 0, 0, 0, 0, 1] { return true }
    if a[0..<5].allSatisfy({ $0 == 0 }), a[5] == 0xFFFF {
      return isLoopback(ipv4: UInt32(a[6]) << 16 | UInt32(a[7]))
    }
    return false
  }

  /// Port of the reference's `isLoopbackHost` for arbitrary text. Never traps; never resolves DNS.
  /// 1. Lower-case; strip one surrounding `[`…`]`; strip one trailing "." when longer than 1.
  /// 2. `localhost` / `*.localhost`: true.
  /// 3. ipaddr.js quirk: `::` followed by four dot-separated decimal parts, each ≤ 255, is read as IPv4-mapped. A URL
  ///    host never has this spelling.
  /// 4. A valid IPv6 (WHATWG parser): `isLoopback(ipv6:)`.
  /// 5. A valid IPv4 in ipaddr.js's shape (1–4 parts, each all digits or `0x` + at least one hex digit) parsed by the
  ///    WHATWG IPv4 parser: `isLoopback(ipv4:)`.
  /// 6. Otherwise false.
  static func isLoopback(host: String) -> Bool {
    var h = host.lowercased()
    if h.hasPrefix("["), h.hasSuffix("]"), h.count >= 2 { h = String(h.dropFirst().dropLast()) }
    if h.count > 1, h.hasSuffix(".") { h.removeLast() }
    if h == "localhost" || h.hasSuffix(".localhost") { return true }
    if h.hasPrefix("::") {
      let parts = h.dropFirst(2).split(separator: ".", omittingEmptySubsequences: false)
      if parts.count == 4, parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (0x30...0x39).contains($0) } }) {
        let octets = parts.compactMap { UInt32($0) }
        if octets.count == 4, octets.allSatisfy({ $0 <= 255 }) {
          return isLoopback(ipv4: octets[0] << 24 | octets[1] << 16 | octets[2] << 8 | octets[3])
        }
      }
    }
    if let v6 = parseIPv6(ArraySlice(h.unicodeScalars)) { return isLoopback(ipv6: v6) }
    let v4Parts = h.split(separator: ".", omittingEmptySubsequences: false)
    let ipaddrShape = (1...4).contains(v4Parts.count) && v4Parts.allSatisfy { part in
      if part.hasPrefix("0x") {
        return part.count > 2 && part.dropFirst(2).unicodeScalars.allSatisfy { $0.hexValue != nil }
      }
      return !part.isEmpty && part.utf8.allSatisfy { (0x30...0x39).contains($0) }
    }
    if ipaddrShape, let v4 = parseIPv4(h) { return isLoopback(ipv4: v4) }
    return false
  }
}
