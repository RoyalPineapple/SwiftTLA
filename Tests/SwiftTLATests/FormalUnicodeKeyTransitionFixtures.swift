import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum FormalUnicodeKeyTransition {
    enum Raw: String, CaseIterable, FiniteTLAValueDomain {
        case decomposed = "e\u{301}"
        static var defaultValue: Self { .decomposed }
        static let finiteValues = allCases
        var tlaValue: TLAValue { .string(rawValue) }
    }

    struct State {
        var values: [FormalString: Int]
        var updated: Bool = false
    }

    enum Action: String, CaseIterable, Sendable { case update }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
            let composed = Expr<FormalString>("é")
            let decomposed = Expr(Raw.decomposed).assuming(FormalString.self)
            let keys = SetExpr<FormalString>.literal(composed, decomposed)
            let state = State.initially(in: scope,
                values: .value(Dictionary<FormalString, Int>.mapping(over: keys) { key in
                    If(key == composed, then: 10, else: 20)
                }))

            Do(Action.update) {
                Guard(!state.updated)
                state.values[decomposed].set(21)
                state.updated.set(true)
            }
            Invariant("ReadsBothKeys") {
                state.values[composed] == 10
                    && If(state.updated, then: state.values[decomposed] == 21, else: state.values[decomposed] == 20)
            }
        }
    }
}
