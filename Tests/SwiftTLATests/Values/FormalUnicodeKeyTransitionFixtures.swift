import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// Strings are Unicode NFC, so a composed "é" and a decomposed "e\u{301}" are one dictionary key.
@TLAModel(.fixture)
enum FormalUnicodeKeyTransition {
    @_FixtureState struct State {
        var values: [String: Int]
        var updated: Bool = false
    }

    enum Action: String, CaseIterable, Sendable { case update }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
            let composed = Expr<String>("é")
            let decomposed = Expr<String>("e\u{301}")
            let keys = SetExpr<String>.literal(composed, decomposed)
            let state = State.initially(in: scope,
                values: .value(Dictionary<String, Int>.mapping(over: keys) { key in
                    If(key == composed, then: 10, else: 20)
                }))

            Do(Action.update) {
                Guard(!state.updated)
                state.values[decomposed].set(21)
                state.updated.set(true)
            }
            Invariant("ReadsOneKey") {
                state.values[composed] == If(state.updated, then: 21, else: 10)
            }
        }
    }
}
