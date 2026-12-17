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

    var seen: Set<Key> = []
    var last: [Key] = []

    @Action("insert") mutating func insert(@In(\Self.keys) key: Key) throws {
        try require(!seen.contains(key))
        seen.insert(key)
        last.append(key)
    }

    @Invariant("seenIsConfigured") var seenIsConfigured: Bool { seen.isSubset(of: keys) }
    @Invariant("lastIsSeen") var lastIsSeen: Bool { last.count == seen.count }
}

/// Qualifies configured symbol chains in order and collects the distinct qualified chains. The state keeps its own
/// copy of the input chains, `heldChains`, because the configuration input already takes the name `chains`.
@TLAModel
struct KeyedChains<Key: TLAKey> {
    let namespace: [Key]
    let chains: [[Key]]
    let expected: [[Key]]
    let expectedDistinct: Set<[Key]>

    var heldChains: [[Key]]
    var visited: Int = 0
    var last: [Key] = []
    var seen: Set<[Key]> = []

    init(namespace: [Key], chains: [[Key]], expected: [[Key]], expectedDistinct: Set<[Key]>) {
        self.namespace = namespace
        self.chains = chains
        self.expected = expected
        self.expectedDistinct = expectedDistinct
        heldChains = chains
    }

    @Action("qualify") mutating func qualify() throws {
        try require(visited < heldChains.count)
        last = namespace + heldChains[visited]
        visited += 1
        seen.insert(last)
    }

    @Invariant("InputChains") var inputChains: Bool { heldChains == chains }
    // `visited` counts the chains qualified so far, so the latest one is at `visited - 1`.
    @Invariant("QualificationOrder") var qualificationOrder: Bool { visited == 0 || last == expected[visited - 1] }
    @Invariant("DistinctQualifications") var distinctQualifications: Bool {
        visited < heldChains.count || seen == expectedDistinct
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

/// The first model declaration in `source`: a struct model, or a builder enum that a test still compiles from text.
func modelDeclaration(_ source: String) throws -> any DeclGroupSyntax {
    try #require(Parser.parse(source: source).statements.compactMap { $0.item.asProtocol(DeclGroupSyntax.self) }.first)
}

/// `keyedVisitSource` with `original` replaced by `replacement`, which must occur in it.
func keyedVisit(replacing original: String, with replacement: String) throws -> String {
    try #require(keyedVisitSource.contains(original), "\(original)")
    return keyedVisitSource.replacingOccurrences(of: original, with: replacement)
}
