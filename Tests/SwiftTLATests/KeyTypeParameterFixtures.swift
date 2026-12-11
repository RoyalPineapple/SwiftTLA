import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLA
@testable import SwiftTLANativeCompiler

/// The source of a model generic over its keys. `insert` adds one key of the configuration to `seen`.
///
/// A generic model cannot be a fixture of this target until the Swift emitter writes `Machine<Key>`, so
/// the tests read it as source and run the compiler on it.
let keyedVisitSource = """
@TLAModel
enum KeyedVisit<Key: Hashable & Sendable> {
    struct Configuration: Sendable {
        // The domain of a key-typed input is `SUBSET Key`, which the renderer and the emitter do not write
        // yet. Until they do, the only domain a model can spell is one of key collections without keys.
        @TLADomain(Set<Set<Key>>([Set<Key>([])])) let keys: Set<Key>
    }

    struct State {
        var seen: Set<Key> = []
        var last: [Key] = []
    }

    enum Action: Hashable, Sendable {
        case insert(key: Key)
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { state, config in
            Do(Action.Label.insert, over: config.keys) { key in
                Guard(!state.seen.contains(key))
                Assign(state.seen, to: state.seen.inserting(key))
                Assign(state.last, to: state.last.appending(key))
            }
            Invariant("seenIsConfigured") { state.seen.isSubset(of: config.keys) }
            Invariant("lastIsSeen") { state.last.count == state.seen.count }
        }
    }
}
"""

/// The states of `KeyedVisit` over `count` keys, counted by hand: a state is a sequence of distinct
/// keys, in the order they were inserted, and `seen` is its set. There are `count! / (count - k)!`
/// sequences of length `k`.
func keyedVisitStateCount(keys count: Int) -> Int {
    (0...count).reduce(0) { total, length in
        total + (0..<length).reduce(1) { product, index in product * (count - index) }
    }
}

/// The model declaration in `source`.
func modelDeclaration(_ source: String) throws -> EnumDeclSyntax {
    try #require(Parser.parse(source: source).statements.compactMap { $0.item.as(EnumDeclSyntax.self) }.first)
}

/// `keyedVisitSource` with `original` replaced by `replacement`, which must occur in it.
func keyedVisit(replacing original: String, with replacement: String) throws -> String {
    try #require(keyedVisitSource.contains(original), "\(original)")
    return keyedVisitSource.replacingOccurrences(of: original, with: replacement)
}
