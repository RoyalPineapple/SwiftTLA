import SwiftTLA
import SwiftTLAMacros

/// Authored `FormalDictionary` storage whose keys, values and members are the author's own formal types:
/// the native dictionary generated code computes with is the same Swift type.
@TLAModel
enum SharedIdentityStateModel {
    enum Key: Int, CaseIterable, FormalCollectionElement { case first = 1, second = 2 }

    struct State {
        var values: FormalDictionary<Key, Int> = [.first: 0, .second: 1]
        var members: FormalDictionary<Key, FormalSet<Key>> = [.first: [], .second: [.first]]
    }

    enum Action: String, CaseIterable, Sendable { case shift }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.shift) {
                Guard(state.values[.first] <= state.values[.second])
                Assign(state.values[.first], to: state.values[.second] + 1)
                Assign(state.members[.first], to: state.members[.second])
            }
            Invariant("Bounded") { state.values[.first] <= state.values[.second] + 1 }
            Invariant("MembersKnown") { state.members[.second].contains(Key.first) }
        }
    }
}
