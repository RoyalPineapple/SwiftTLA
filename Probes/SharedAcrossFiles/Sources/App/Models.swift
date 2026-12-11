import ProbeKit
import SharedFormal

@attached(member, names: named(typeFacts), named(tlaModules), named(invariants))
macro AppModel() = #externalMacro(module: "AppModelPlugin", type: "AppModelMacro")

/// Calls a library in another module and reads a field of a shared record from another module.
@AppModel
enum Warehouse {
    struct State {
        var items: [Int]
        var owner: Node
        var limit: Int
    }

    static func withinLimit(_ state: State) -> Bool {
        Tally.total(state.items) <= state.limit + state.owner.id
    }

    static func usesTheLibraryPredicate(_ state: State) -> Bool {
        Tally.within(Tally.total(state.items), state.limit) || state.owner.id == 0
    }
}

/// The German case: the abstract model and the refining model use ONE `CacheState` and ONE `Node`.
@AppModel
enum AbstractCache {
    struct State {
        var cache: [Node: CacheState]
        var line: CacheState
    }

    static func lineIsKnown(_ state: State) -> Bool {
        state.line == CacheState.invalid || state.line == CacheState.shared || state.line == CacheState.exclusive
    }
}

@AppModel
enum RefiningCache {
    struct State {
        var cache: [Node: CacheState]
        var line: CacheState
        var pending: Int
    }

    static func notExclusiveWhilePending(_ state: State) -> Bool {
        state.pending == 0 || state.line != CacheState.exclusive
    }

    /// `from:`, not `projecting:`: Swift accepts these only because both sides are the same declared type.
    static func refinement(_ state: State) -> [StateMapping<AbstractCache.State>] {
        [Map(\.cache, from: state.cache), Map(\.line, from: state.line)]
    }
}
