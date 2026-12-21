import SwiftTLA
import SwiftTLAMacros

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
