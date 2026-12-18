import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLA
import SwiftTLAMacros
import Testing

/// A model generic over its keys. `insert` adds one configured key to `seen` and to the end of `last`,
/// once. Its states are the sequences of distinct keys.
@TLAModel
struct KeyedVisit<Key: TLAKey> {
    let keys: Set<Key>

    private(set) var seen: Set<Key> = []
    private(set) var last: [Key] = []

    @Action mutating func insert(@In(\Self.keys) key: Key) throws {
        try #when(!seen.contains(key))
        seen.insert(key)
        last.append(key)
    }

    @Invariant var seenIsConfigured: Bool { seen.isSubset(of: keys) }
    @Invariant var lastIsSeen: Bool { last.count == seen.count }
}

/// Qualifies configured symbol chains in order and collects the distinct qualified chains. The state keeps
/// its own copy of the configured chains in `inputChains`: a state field cannot share the configuration's name.
@TLAModel
struct KeyedChains<Key: TLAKey> {
    let namespace: [Key]
    let chains: [[Key]]
    let expected: [[Key]]
    let expectedDistinct: Set<[Key]>

    private(set) var inputChains: [[Key]]
    private(set) var visited = 0
    private(set) var last: [Key] = []
    private(set) var seen: Set<[Key]> = []

    init(namespace: [Key], chains: [[Key]], expected: [[Key]], expectedDistinct: Set<[Key]>) {
        self.namespace = namespace
        self.chains = chains
        self.expected = expected
        self.expectedDistinct = expectedDistinct
        inputChains = chains
    }

    @Action mutating func qualify() throws {
        try #when(visited < inputChains.count)
        last = namespace + inputChains[visited]
        visited += 1
        seen.insert(last)
    }

    @TLAName("InputChains") @Invariant var keepsInputChains: Bool { inputChains == chains }
    @TLAName("QualificationOrder") @Invariant var qualifiesInOrder: Bool {
        visited == 0 || last == expected[visited - 1]
    }
    @TLAName("DistinctQualifications") @Invariant var collectsDistinctQualifications: Bool {
        visited < inputChains.count || seen == expectedDistinct
    }
}

/// An app's own key type. It conforms to `TLAKey` with one empty extension: its formal value is its raw value.
struct ModuleName: RawRepresentable, Hashable, Sendable {
    let rawValue: String
}

extension ModuleName: TLAKey {}

/// The states of `KeyedVisit` over `count` keys, counted by hand: a state is a sequence of distinct
/// keys, in the order they were inserted, and `seen` is its set. There are `count! / (count - k)!`
/// sequences of length `k`.
func keyedVisitStateCount(keys count: Int) -> Int {
    (0...count).reduce(0) { total, length in
        total + (0..<length).reduce(1) { product, index in product * (count - index) }
    }
}

/// This file, which holds the source the compiler reads.
let keyTypeParameterFixtures = URL(fileURLWithPath: #filePath)

/// The source of `KeyedVisit`, as the macro reads it.
let keyedVisitSource: String = {
    let file = (try? String(contentsOf: keyTypeParameterFixtures, encoding: .utf8)) ?? ""
    let declaration = Parser.parse(source: file).statements.compactMap { $0.item.as(StructDeclSyntax.self) }
        .first { $0.name.text == "KeyedVisit" }
    return declaration?.trimmedDescription ?? ""
}()

/// The model declaration in `source`.
func modelDeclaration(_ source: String) throws -> StructDeclSyntax {
    try #require(Parser.parse(source: source).statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
}

/// `keyedVisitSource` with `original` replaced by `replacement`, which must occur in it.
func keyedVisit(replacing original: String, with replacement: String) throws -> String {
    try #require(keyedVisitSource.contains(original), "\(original)")
    return keyedVisitSource.replacingOccurrences(of: original, with: replacement)
}
