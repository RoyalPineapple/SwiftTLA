import SwiftTLA
import SwiftTLAMacros

/// `KeyedVisit` with one distinguished key: any configured key may be inserted, but `first` must be
/// inserted first. The configuration names `first`, so a renaming of `Key` that moves it is not a
/// symmetry of this model, although the model is generic over an equality-only `Key`.
@TLAModel
struct RootedVisit<Key: TLAKey> {
    let keys: Set<Key>
    let first: Key

    private(set) var seen: Set<Key> = []
    private(set) var last: [Key] = []

    @Action mutating func insert(@In(\Self.keys) key: Key) throws {
        try #when(!seen.contains(key))
        try #when(key == first || seen.contains(first))
        seen.insert(key)
        last.append(key)
    }

    @Invariant var seenIsConfigured: Bool { seen.isSubset(of: keys) }
}

/// `KeyedVisit` with a temporal property. TLC cannot check a temporal property on a symmetry-reduced
/// graph, so a scenario that selects it gets no symmetry.
@TLAModel
struct SettlingKeyedVisit<Key: TLAKey> {
    let keys: Set<Key>

    private(set) var seen: Set<Key> = []

    @Action mutating func insert(@In(\Self.keys) key: Key) throws {
        try #when(!seen.contains(key))
        seen.insert(key)
    }

    @Invariant var seenIsConfigured: Bool { seen.isSubset(of: keys) }
    @Temporal var settles: TemporalProperty { .eventually(seen == keys) }
}
