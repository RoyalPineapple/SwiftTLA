import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum FairRefinementTarget {
    struct Configuration {
        @TLADomain(Set<Int>([1])) package let N: Int
    }

    struct State {
        var value: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "FairRefinementTarget") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope, value: .value(0))
            Constant("EnabledValue", true)
            Constant("FiniteValues", SetExpr<Int>(1, 2))
            Constant("TextValue", "left = right")
            Constant("Minimum", -1)
            Constant("QuotedText", "a\"b")

            let advance = Do(Action.advance, when: state.value == 0) {
                Assign(state.value, to: config.N)
            }
            advance
            WeakFairness(advance)
            SwiftTLA.Validation("FairTarget") {
                Bind(config.N, to: 1)
            }
        }
    }
}

@TLAModel
enum StutteringRefinementSource {
    struct Configuration {
        @TLADomain(Set<Bool>([false, true])) package let flag: Bool
    }

    struct State {
        var value: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case stay
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "StutteringRefinementSource") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope, value: .value(0))
            Do(Action.stay, when: config.flag || !config.flag) { Skip() }
            Do(Action.advance, when: state.value == 0) { Assign(state.value, to: 1) }

            let abstract = Instance(of: FairRefinementTarget.Machine.self) { Bind(\.N, to: 1) }
            abstract
            let Full = Refinement(instance: abstract) {
                Map(\.value, from: state.value)
            }
            Full
            let Safety = Refinement(instance: abstract, behavior: .initialAndNext) {
                Map(\.value, from: state.value)
            }
            Safety
        }
    }
}
