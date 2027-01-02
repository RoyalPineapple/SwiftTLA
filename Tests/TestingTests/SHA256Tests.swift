import Foundation
import Testing
@testable import SwiftTLA

/// The library's own SHA-256 against the published FIPS 180-2 test vectors.
@Suite struct SHA256Tests {
    @Test("Known messages hash to their published digests", arguments: [
        ("", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
        ("abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),
        ("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq",
         "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"),
    ])
    func knownDigest(message: String, digest: String) {
        #expect(hex(SHA256.hash(data: Array(message.utf8))) == digest)
    }

    @Test("A million a's fed in uneven pieces match the one-shot digest")
    func piecewise() {
        let message = [UInt8](repeating: UInt8(ascii: "a"), count: 1_000_000)
        var hasher = SHA256()
        var start = 0
        for size in [1, 63, 64, 65, 127, 1000] where start < message.count {
            hasher.update(data: message[start..<min(start + size, message.count)])
            start += size
        }
        hasher.update(data: message[start...])
        let expected = "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0"
        #expect(hex(hasher.finalize()) == expected)
        #expect(hex(SHA256.hash(data: message)) == expected)
    }

    private func hex(_ digest: some Sequence<UInt8>) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
