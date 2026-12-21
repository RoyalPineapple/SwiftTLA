import Foundation

/// Encode formal strings as TLA+ literals that TLC can read and Swift can decode exactly.
package enum FormalStringEncoding {
    package static let prefix = "__SwiftTLA_UTF8_V1__"
    package static let declaration = "\\* SwiftTLA formal strings: utf8-v1"

    /// Swift source strings compare by canonical equivalence. A string supplied
    /// by an existing formal model keeps its exact bytes and skips this conversion.
    package static func canonicalSource(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping
    }

    package static func declare(in source: String, configuration: String = "") -> String {
        guard source.contains(prefix) || configuration.contains(prefix), let endOfHeader = source.firstIndex(of: "\n") else { return source }
        let remainder = source[source.index(after: endOfHeader)...]
        guard !remainder.hasPrefix(declaration + "\n") else { return source }
        return String(source[...endOfHeader]) + declaration + "\n" + remainder
    }

    package static func encode(_ value: String) -> String {
        let bytes = value.utf8
        guard !bytes.allSatisfy(isLiteralASCII) || bytes.starts(with: prefix.utf8) else {
            return value
        }
        let digits = Array("0123456789ABCDEF".utf8)
        var encoded = prefix
        encoded.reserveCapacity(prefix.utf8.count + bytes.count * 2)
        for byte in bytes {
            encoded.append(Character(UnicodeScalar(digits[Int(byte >> 4)])))
            encoded.append(Character(UnicodeScalar(digits[Int(byte & 0x0F)])))
        }
        return encoded
    }

    package static func decode(_ value: String) -> String? {
        guard value.utf8.starts(with: prefix.utf8) else { return value }
        let digits = value.utf8.dropFirst(prefix.utf8.count)
        guard digits.count.isMultiple(of: 2) else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(digits.count / 2)
        var iterator = digits.makeIterator()
        while let high = iterator.next(), let low = iterator.next() {
            guard let high = hexDigit(high), let low = hexDigit(low) else { return nil }
            bytes.append(high << 4 | low)
        }
        guard let decoded = String(bytes: bytes, encoding: .utf8),
              encode(decoded).utf8.elementsEqual(value.utf8) else { return nil }
        return decoded
    }

    // Keep the standard TLA escapes, and encode the remaining control bytes as hex.
    private static func isLiteralASCII(_ byte: UInt8) -> Bool {
        (32...126).contains(byte) || byte == 9 || byte == 10 || byte == 12 || byte == 13
    }

    private static func hexDigit(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 48...57: byte - 48
        case 65...70: byte - 55
        default: nil
        }
    }
}
