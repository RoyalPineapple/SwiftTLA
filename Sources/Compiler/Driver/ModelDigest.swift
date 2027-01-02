import Foundation
import struct SwiftTLA.SHA256
import struct SwiftTLACheckedModel.Name
import struct SwiftTLACheckedModel.SourceSpan
import enum SwiftTLACheckedModel.ModelType

/// A SHA-256 digest of an `Encodable` value, taken while its `encode(to:)` runs: no encoded tree is built.
///
/// Each value is reduced to 32 bytes from its kind and its parts' digests. A keyed container's entries and the
/// elements of a `Set` or `Dictionary` are sorted by digest of their key, so neither hash order nor the order in
/// which a value writes its keys changes the result. ``SourceSpan`` values are left out, so a model's digest follows
/// what it says and not where in its file it was written. A ``Name``'s report label is presentation and is left
/// out too, so renaming a label keeps the digest. Each distinct ``ModelType`` is digested once.
struct ModelDigest {
    typealias Digest = [UInt8]

    static func of(_ value: some Encodable) throws -> String {
        let hasher = Walker()
        return try hasher.digest(value).map { String(format: "%02x", $0) }.joined()
    }

    /// The digests of repeated parts, kept for one value.
    fileprivate final class Walker {
        var types: [ModelType: Digest] = [:]

        func digest(_ value: some Encodable) throws -> Digest {
            if value is SourceSpan { return Self.leaf(0x00, []) }
            if let name = value as? Name, name.displayLabel != nil {
                return try encoded(Name(name.swift, tla: name.tla))
            }
            if let type = value as? ModelType {
                if let known = types[type] { return known }
                let made = try encoded(value)
                types[type] = made
                return made
            }
            if let unordered = value as? any DigestUnordered {
                return Self.leaf(0x55, try unordered.elementDigests(self).sorted { $0.lexicographicallyPrecedes($1) }.flatMap(\.self))
            }
            return try encoded(value)
        }

        private func encoded(_ value: some Encodable) throws -> Digest {
            let node = Node()
            try value.encode(to: NodeEncoder(node: node, hasher: self, codingPath: []))
            return node.finish()
        }

        static func leaf(_ tag: UInt8, _ bytes: [UInt8]) -> Digest {
            var sha = SHA256()
            sha.update(data: [tag])
            withUnsafeBytes(of: UInt64(bytes.count).littleEndian) { sha.update(bufferPointer: $0) }
            sha.update(data: bytes)
            return Array(sha.finalize())
        }
    }

    /// What one `encode(to:)` wrote, finished once it returns. Parts that are themselves containers stay nodes until
    /// then, as Swift's nested containers need.
    fileprivate final class Node {
        enum Part { case done(Digest), node(Node) }
        enum Content { case none, keyed([(key: String, part: Part)]), unkeyed([Part]), single(Digest) }
        var content = Content.none

        func finish() -> Digest {
            func resolve(_ part: Part) -> Digest {
                switch part {
                case .done(let digest): digest
                case .node(let node): node.finish()
                }
            }
            switch content {
            case .none: return Walker.leaf(0x4E, [])
            case .single(let digest): return digest
            case .unkeyed(let parts): return Walker.leaf(0x41, parts.flatMap(resolve))
            case .keyed(let entries):
                let resolved = entries.map { (key: Walker.leaf(0x4B, Array($0.key.utf8)), value: resolve($0.part)) }
                return Walker.leaf(0x4B, resolved.sorted { $0.key.lexicographicallyPrecedes($1.key) }.flatMap { $0.key + $0.value })
            }
        }

        func add(_ key: String, _ part: Part) {
            switch content {
            case .keyed(var entries):
                content = .none
                entries.append((key, part))
                content = .keyed(entries)
            case .none: content = .keyed([(key, part)])
            default: mixed()
            }
        }

        func append(_ part: Part) {
            switch content {
            case .unkeyed(var parts):
                content = .none
                parts.append(part)
                content = .unkeyed(parts)
            case .none: content = .unkeyed([part])
            default: mixed()
            }
        }

        func set(_ digest: Digest) {
            guard case .none = content else { mixed() }
            content = .single(digest)
        }

        /// One `encode(to:)` wrote through two kinds of container, or one value twice: a digest of either alone
        /// would leave the other out.
        func mixed() -> Never {
            preconditionFailure("ModelDigest: a value's encode(to:) mixed container kinds")
        }
    }

    private struct NodeEncoder: Encoder {
        let node: Node
        let hasher: Walker
        var codingPath: [any CodingKey]
        var userInfo: [CodingUserInfoKey: Any] { [:] }

        func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
            switch node.content {
            case .none: node.content = .keyed([])
            case .keyed: break
            default: node.mixed()
            }
            return KeyedEncodingContainer(Keyed(node: node, hasher: hasher, codingPath: codingPath))
        }

        func unkeyedContainer() -> any UnkeyedEncodingContainer {
            switch node.content {
            case .none: node.content = .unkeyed([])
            case .unkeyed: break
            default: node.mixed()
            }
            return Unkeyed(node: node, hasher: hasher, codingPath: codingPath)
        }

        func singleValueContainer() -> any SingleValueEncodingContainer { Single(node: node, hasher: hasher, codingPath: codingPath) }
    }

    private struct Keyed<Key: CodingKey>: KeyedEncodingContainerProtocol {
        let node: Node
        let hasher: Walker
        var codingPath: [any CodingKey]

        mutating func encodeNil(forKey key: Key) throws { node.add(key.stringValue, .done(Scalar.null)) }
        mutating func encode(_ value: Bool, forKey key: Key) throws { node.add(key.stringValue, .done(Scalar.bool(value))) }
        mutating func encode(_ value: String, forKey key: Key) throws { node.add(key.stringValue, .done(Scalar.string(value))) }
        mutating func encode(_ value: Double, forKey key: Key) throws { node.add(key.stringValue, .done(Scalar.double(value))) }
        mutating func encode(_ value: Float, forKey key: Key) throws { node.add(key.stringValue, .done(Scalar.double(Double(value)))) }
        mutating func encode(_ value: Int, forKey key: Key) throws { node.add(key.stringValue, .done(Scalar.int(Int64(value)))) }
        mutating func encode(_ value: Int8, forKey key: Key) throws { node.add(key.stringValue, .done(Scalar.int(Int64(value)))) }
        mutating func encode(_ value: Int16, forKey key: Key) throws { node.add(key.stringValue, .done(Scalar.int(Int64(value)))) }
        mutating func encode(_ value: Int32, forKey key: Key) throws { node.add(key.stringValue, .done(Scalar.int(Int64(value)))) }
        mutating func encode(_ value: Int64, forKey key: Key) throws { node.add(key.stringValue, .done(Scalar.int(value))) }
        mutating func encode(_ value: UInt, forKey key: Key) throws { node.add(key.stringValue, .done(Scalar.uint(UInt64(value)))) }
        mutating func encode(_ value: UInt8, forKey key: Key) throws { node.add(key.stringValue, .done(Scalar.uint(UInt64(value)))) }
        mutating func encode(_ value: UInt16, forKey key: Key) throws { node.add(key.stringValue, .done(Scalar.uint(UInt64(value)))) }
        mutating func encode(_ value: UInt32, forKey key: Key) throws { node.add(key.stringValue, .done(Scalar.uint(UInt64(value)))) }
        mutating func encode(_ value: UInt64, forKey key: Key) throws { node.add(key.stringValue, .done(Scalar.uint(value))) }
        mutating func encode(_ value: some Encodable, forKey key: Key) throws {
            node.add(key.stringValue, .done(try hasher.digest(value)))
        }

        mutating func nestedContainer<NestedKey: CodingKey>(keyedBy keyType: NestedKey.Type, forKey key: Key)
            -> KeyedEncodingContainer<NestedKey> {
            let child = Node()
            node.add(key.stringValue, .node(child))
            return NodeEncoder(node: child, hasher: hasher, codingPath: codingPath + [key]).container(keyedBy: keyType)
        }

        mutating func nestedUnkeyedContainer(forKey key: Key) -> any UnkeyedEncodingContainer {
            let child = Node()
            node.add(key.stringValue, .node(child))
            return NodeEncoder(node: child, hasher: hasher, codingPath: codingPath + [key]).unkeyedContainer()
        }

        mutating func superEncoder() -> any Encoder { superEncoder(named: "super") }
        mutating func superEncoder(forKey key: Key) -> any Encoder { superEncoder(named: key.stringValue) }
        private func superEncoder(named name: String) -> any Encoder {
            let child = Node()
            node.add(name, .node(child))
            return NodeEncoder(node: child, hasher: hasher, codingPath: codingPath)
        }
    }

    private struct Unkeyed: UnkeyedEncodingContainer {
        let node: Node
        let hasher: Walker
        var codingPath: [any CodingKey]
        var count: Int {
            if case .unkeyed(let parts) = node.content { return parts.count }
            return 0
        }

        mutating func encodeNil() throws { node.append(.done(Scalar.null)) }
        mutating func encode(_ value: Bool) throws { node.append(.done(Scalar.bool(value))) }
        mutating func encode(_ value: String) throws { node.append(.done(Scalar.string(value))) }
        mutating func encode(_ value: Double) throws { node.append(.done(Scalar.double(value))) }
        mutating func encode(_ value: Float) throws { node.append(.done(Scalar.double(Double(value)))) }
        mutating func encode(_ value: Int) throws { node.append(.done(Scalar.int(Int64(value)))) }
        mutating func encode(_ value: Int8) throws { node.append(.done(Scalar.int(Int64(value)))) }
        mutating func encode(_ value: Int16) throws { node.append(.done(Scalar.int(Int64(value)))) }
        mutating func encode(_ value: Int32) throws { node.append(.done(Scalar.int(Int64(value)))) }
        mutating func encode(_ value: Int64) throws { node.append(.done(Scalar.int(value))) }
        mutating func encode(_ value: UInt) throws { node.append(.done(Scalar.uint(UInt64(value)))) }
        mutating func encode(_ value: UInt8) throws { node.append(.done(Scalar.uint(UInt64(value)))) }
        mutating func encode(_ value: UInt16) throws { node.append(.done(Scalar.uint(UInt64(value)))) }
        mutating func encode(_ value: UInt32) throws { node.append(.done(Scalar.uint(UInt64(value)))) }
        mutating func encode(_ value: UInt64) throws { node.append(.done(Scalar.uint(value))) }
        mutating func encode(_ value: some Encodable) throws { node.append(.done(try hasher.digest(value))) }

        mutating func nestedContainer<NestedKey: CodingKey>(keyedBy keyType: NestedKey.Type) -> KeyedEncodingContainer<NestedKey> {
            let child = Node()
            node.append(.node(child))
            return NodeEncoder(node: child, hasher: hasher, codingPath: codingPath).container(keyedBy: keyType)
        }

        mutating func nestedUnkeyedContainer() -> any UnkeyedEncodingContainer {
            let child = Node()
            node.append(.node(child))
            return NodeEncoder(node: child, hasher: hasher, codingPath: codingPath).unkeyedContainer()
        }

        mutating func superEncoder() -> any Encoder {
            let child = Node()
            node.append(.node(child))
            return NodeEncoder(node: child, hasher: hasher, codingPath: codingPath)
        }
    }

    private struct Single: SingleValueEncodingContainer {
        let node: Node
        let hasher: Walker
        var codingPath: [any CodingKey]

        private func set(_ digest: Digest) { node.set(digest) }
        mutating func encodeNil() throws { set(Scalar.null) }
        mutating func encode(_ value: Bool) throws { set(Scalar.bool(value)) }
        mutating func encode(_ value: String) throws { set(Scalar.string(value)) }
        mutating func encode(_ value: Double) throws { set(Scalar.double(value)) }
        mutating func encode(_ value: Float) throws { set(Scalar.double(Double(value))) }
        mutating func encode(_ value: Int) throws { set(Scalar.int(Int64(value))) }
        mutating func encode(_ value: Int8) throws { set(Scalar.int(Int64(value))) }
        mutating func encode(_ value: Int16) throws { set(Scalar.int(Int64(value))) }
        mutating func encode(_ value: Int32) throws { set(Scalar.int(Int64(value))) }
        mutating func encode(_ value: Int64) throws { set(Scalar.int(value)) }
        mutating func encode(_ value: UInt) throws { set(Scalar.uint(UInt64(value))) }
        mutating func encode(_ value: UInt8) throws { set(Scalar.uint(UInt64(value))) }
        mutating func encode(_ value: UInt16) throws { set(Scalar.uint(UInt64(value))) }
        mutating func encode(_ value: UInt32) throws { set(Scalar.uint(UInt64(value))) }
        mutating func encode(_ value: UInt64) throws { set(Scalar.uint(value)) }
        mutating func encode(_ value: some Encodable) throws { set(try hasher.digest(value)) }
    }

    /// The digest of one plain value, tagged with its kind so that `1`, `"1"` and `true` differ.
    private enum Scalar {
        static let null = Walker.leaf(0x30, [])
        static func bool(_ value: Bool) -> Digest { Walker.leaf(0x31, [value ? 1 : 0]) }
        static func string(_ value: String) -> Digest { Walker.leaf(0x32, Array(value.utf8)) }
        static func double(_ value: Double) -> Digest { Walker.leaf(0x33, bytes(value.bitPattern)) }
        static func int(_ value: Int64) -> Digest { Walker.leaf(0x34, bytes(UInt64(bitPattern: value))) }
        static func uint(_ value: UInt64) -> Digest { Walker.leaf(0x35, bytes(value)) }
        private static func bytes(_ value: UInt64) -> [UInt8] { withUnsafeBytes(of: value.littleEndian) { Array($0) } }
    }
}

/// A collection whose order means nothing: its digest sorts its elements' digests.
private protocol DigestUnordered {
    func elementDigests(_ hasher: ModelDigest.Walker) throws -> [ModelDigest.Digest]
}

extension Set: DigestUnordered where Element: Encodable {
    fileprivate func elementDigests(_ hasher: ModelDigest.Walker) throws -> [ModelDigest.Digest] {
        try map { try hasher.digest($0) }
    }
}

extension Dictionary: DigestUnordered where Key: Encodable, Value: Encodable {
    fileprivate func elementDigests(_ hasher: ModelDigest.Walker) throws -> [ModelDigest.Digest] {
        try map { try hasher.digest($0.key) + hasher.digest($0.value) }
    }
}
