import SwiftTLA
import SwiftTLAMacros

/// Authored `FormalDictionary` storage whose keys, values and members are the author's own formal types:
/// the native dictionary generated code computes with is the same Swift type.
@TLAModel
struct SharedIdentityStateModel {
    enum Key: Int, CaseIterable, FormalCollectionElement { case first = 1, second = 2 }

    private(set) var values: FormalDictionary<Key, Int> = [.first: 0, .second: 1]
    private(set) var members: FormalDictionary<Key, FormalSet<Key>> = [
        Key.first: FormalSet<Key>([]), Key.second: FormalSet<Key>([Key.first]),
    ]

    @Action mutating func shift() throws {
        try require(values[.first]! <= values[.second]!)
        values[.first] = values[.second]! + 1
        members[.first] = members[.second]!
    }

    @TLAName("Bounded") @Invariant var bounded: Bool { values[.first]! <= values[.second]! + 1 }
    @TLAName("MembersKnown") @Invariant var membersKnown: Bool { members[.second]!.contains(Key.first) }
}
