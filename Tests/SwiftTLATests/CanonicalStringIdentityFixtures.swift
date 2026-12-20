import SwiftTLA
import SwiftTLAMacros

/// Strings that differ only in the spelling of "é": composed (U+00E9) or decomposed (U+0065 U+0301).
@TLAModel
enum CanonicalStringIdentityModel {
    struct State {
        var names: Set<String> = ["\u{e9}"]
        var last: String = "\u{e9}"
    }

    enum Action: Hashable, Sendable {
        case add(name: String)
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.Label.add, over: SetExpr<String>("e\u{301}", "\u{e9}")) { name in
                Assign(state.names, to: state.names.union(SetExpr<String>.literal(name)))
                Assign(state.last, to: name)
            }
            Invariant("OneName") { state.names.cardinality == 1 }
        }
    }
}
