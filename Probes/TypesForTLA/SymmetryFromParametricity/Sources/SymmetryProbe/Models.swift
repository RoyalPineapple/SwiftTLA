/// Two models written the way a generic `@TLAModel` is: generic over `Key`, which is only `Hashable`.
/// Nothing here can order a key, do arithmetic on one, or invent one: every key a step uses comes from
/// the configuration or from the state. That is the whole premise of symmetry from parametricity.

/// A model's state, configuration and steps. `successors` is the generated machine's one step body.
protocol GenericModel {
    associatedtype Key: Hashable & Sendable
    associatedtype Configuration: KeyRenamable & Equatable where Configuration.Key == Key
    associatedtype State: KeyRenamable & Hashable where State.Key == Key
    static func initial(_ configuration: Configuration) -> [State]
    static func successors(of state: State, _ configuration: Configuration) -> [State]
}

/// A value whose keys can be renamed. The emitter knows every `State` and `Configuration` layout, so it
/// can write this function for each one: it is the functor map of the type over `Key`.
protocol KeyRenamable {
    associatedtype Key: Hashable
    func renamingKeys(_ rename: (Key) -> Key) -> Self
}

/// `KeyedVisit` from the generic models tests: insert each configured key once, remembering the order.
enum KeyedVisit<Key: Hashable & Sendable>: GenericModel {
    struct Configuration: KeyRenamable, Equatable {
        var keys: Set<Key>
        func renamingKeys(_ rename: (Key) -> Key) -> Self { Self(keys: Set(keys.map(rename))) }
    }

    struct State: KeyRenamable, Hashable {
        var seen: Set<Key> = []
        var last: [Key] = []
        func renamingKeys(_ rename: (Key) -> Key) -> Self {
            Self(seen: Set(seen.map(rename)), last: last.map(rename))
        }
    }

    static func initial(_ configuration: Configuration) -> [State] { [State()] }

    static func successors(of state: State, _ configuration: Configuration) -> [State] {
        configuration.keys.filter { !state.seen.contains($0) }.map { key in
            State(seen: state.seen.union([key]), last: state.last + [key])
        }
    }
}

/// `KeyedClosure` from the generic models benchmark, reduced to its graph: a configured successor relation
/// and seeds. Its configuration names particular keys, so `Permutations(Key)` is NOT sound for it; only
/// permutations that fix the configuration are.
enum KeyedReach<Key: Hashable & Sendable>: GenericModel {
    struct Configuration: KeyRenamable, Equatable {
        var successors: [Key: Set<Key>]
        var seeds: Set<Key>
        func renamingKeys(_ rename: (Key) -> Key) -> Self {
            Self(successors: Dictionary(uniqueKeysWithValues: successors.map { (rename($0.key), Set($0.value.map(rename))) }),
                 seeds: Set(seeds.map(rename)))
        }
    }

    struct State: KeyRenamable, Hashable {
        var reached: Set<Key> = []
        func renamingKeys(_ rename: (Key) -> Key) -> Self { Self(reached: Set(reached.map(rename))) }
    }

    static func initial(_ configuration: Configuration) -> [State] { [State()] }

    static func successors(of state: State, _ configuration: Configuration) -> [State] {
        let frontier = state.reached.isEmpty
            ? configuration.seeds
            : state.reached.reduce(into: Set<Key>()) { $0.formUnion(configuration.successors[$1, default: []]) }
        return frontier.subtracting(state.reached).map { State(reached: state.reached.union([$0])) }
    }
}
