import Crypto
import Foundation

/// A replay process cannot use Swift's per-process hash seed. Seal the raw endpoint and
/// ordered delivery evidence while they are live. No second snapshot goes into the journal.
struct DiscoveryDigest {
    private var bytes = Data()

    static func of(_ state: TLAStateProjection, _ receipt: TurnReceipt?) throws -> Data {
        var digest = Self()
        digest.add(state.entries.count)
        for field in state.entries {
            digest.add(field.token.description)
            digest.add(field.value)
        }
        try digest.add(receipt)
        return Data(SHA256.hash(data: digest.bytes))
    }

    private mutating func add(_ n: Int) {
        withUnsafeBytes(of: Int64(n).littleEndian) { bytes.append(contentsOf: $0) }
    }

    private mutating func add(_ text: String) {
        add(text.utf8.count)
        bytes.append(contentsOf: text.utf8)
    }

    /// The Codable representations of sets and functions intentionally have no iteration order.
    private mutating func add(_ value: TLAValue) {
        switch value {
        case .int(let n): bytes.append(0); add(n)
        case .bool(let flag): bytes.append(flag ? 1 : 2)
        case .string(let text): bytes.append(3); add(text)
        case .constant(let text): bytes.append(4); add(text)
        case .tuple(let values):
            bytes.append(5)
            add(values.count)
            for element in values { add(element) }
        case .set(let values):
            bytes.append(6)
            add(values.count)
            for element in values.sorted() { add(element) }
        case .function(let values):
            bytes.append(7)
            add(values.count)
            for (key, result) in values.sorted(by: { $0.key < $1.key }) {
                add(key)
                add(result)
            }
        case .record(let record):
            bytes.append(8)
            add(record.fields.count)
            for field in record.fields {
                add(field.name)
                add(field.value)
            }
        }
    }

    private mutating func add(_ output: TransitionEffectObservation) throws {
        add(try output.formalValue)
        add(output.copyNumber ?? -1)
        add(output.retirement?.count ?? -1)
        for hop in output.retirement ?? [] {
            add(hop.role)
            add(hop.requirement)
            add(hop.copy ?? -1)
        }
    }

    private mutating func add(_ receipt: TurnReceipt?) throws {
        guard let receipt else { bytes.append(0); return }
        bytes.append(1)
        add(receipt.inside ?? -1)
        add(receipt.taken.count)
        for handler in receipt.taken {
            add(handler.owner)
            add(handler.sender)
            add(handler.method)
            try add(handler.output)
        }
        add(receipt.nested.count)
        for (index, nested) in receipt.nested.sorted(by: { $0.key < $1.key }) {
            add(index)
            try add(nested)
        }
        add(receipt.outputs.count)
        for output in receipt.outputs { try add(output) }
        add(receipt.posts.count)
        for post in receipt.posts {
            add(post.owner)
            add(post.role)
            try add(post.request)
        }
        bytes.append(receipt.reply == nil ? 0 : 1)
        if let reply = receipt.reply { try add(reply) }
    }
}
