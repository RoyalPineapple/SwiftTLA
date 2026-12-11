import Foundation
import SwiftTLA
import SwiftTLAMacros
import SwiftTLANativeCompiler

/// `KeyedVisit` with one distinguished key: `insert` may add any configured key, but `first` must be
/// inserted first. The configuration names `first`, so a permutation of `Key` that moves it is not a
/// symmetry of this model, even though the model is generic over an equality-only `Key`.
@TLAModel
enum RootedVisit<Key: TLAKey> {
    struct Configuration: Sendable {
        let keys: Set<Key>
        let first: Key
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
                Guard(key == config.first || state.seen.contains(config.first))
                Assign(state.seen, to: state.seen.inserting(key))
                Assign(state.last, to: state.last.appending(key))
            }
            Invariant("seenIsConfigured") { state.seen.isSubset(of: config.keys) }
        }
    }
}

let source = URL(fileURLWithPath: #filePath)
let model = try CompiledModel(contentsOf: source, declarationNamed: "RootedVisit")
let keys = SwiftTLA.ModelValue.first(4)
let rendered = try model.render(configuration: RootedVisit<SwiftTLA.ModelValue>.Configuration(
    keys: Set(keys), first: keys[0]))
print("---- RootedVisit.tla ----\n" + rendered.tlaBundle.tla)
print("---- RootedVisit.cfg ----\n" + rendered.tlaBundle.cfg)
