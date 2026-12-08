import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum FiniteRandomSubsetInitialModel {
    struct State {
        var chosen: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case stay
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                chosen: .oneOf(RandomSubset(
                    upTo: 2, from: SetExpr<Int>.literal(1, 2, 3)
                )))
            Extends(.randomization)
            let finiteRandomSubsetInitialModel = Algorithm(label: "FiniteRandomSubsetInitialModel") {
                Do(Action.stay) { Assign(state.chosen, to: state.chosen) }
            }
            finiteRandomSubsetInitialModel
        }
    }
}

@TLAModel
enum RandomSubsetFunctionModel {
    struct State {
        var samples: [Int: Bool]
    }

    enum Action: String, CaseIterable, Sendable {
        case stay
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                samples: .oneOf(RandomSubset(
                    upTo: 100,
                    from: Functions(from: IntRange(1, through: 30), to: SetExpr<Bool>.literal(false, true))
                )))
            Extends(.randomization)
            let randomSubsetFunctionModel = Algorithm(label: "RandomSubsetFunctionModel") {
                Do(Action.stay) { Assign(state.samples, to: state.samples) }
            }
            randomSubsetFunctionModel
        }
    }
}

@TLAModel
enum RandomSubsetCountModel {
    struct State {
        var limit: Int
        var chosen: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case stay
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                limit: .oneOf(SetExpr<Int>.literal(-1, 0)),
                chosen: .oneOf(RandomSubset(
                    upTo: State.initial(\.limit), from: SetExpr<Int>.literal(1)
                )))
            Extends(.randomization)
            let randomSubsetCountModel = Algorithm(label: "RandomSubsetCountModel") {
                Do(Action.stay) {
                    Assign(state.limit, to: state.limit)
                    Assign(state.chosen, to: state.chosen)
                }
            }
            randomSubsetCountModel
        }
    }
}

@TLAModel
enum MixedInitialEvaluationModel {
    struct State {
        var limit: Int
        var chosen: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case stay
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                limit: .oneOf(SetExpr<Int>.literal(-1, 1)),
                chosen: .oneOf(RandomSubset(
                    upTo: State.initial(\.limit), from: SetExpr<Int>.literal(7)
                )))
            Extends(.randomization)
            let mixedInitialEvaluationModel = Algorithm(label: "MixedInitialEvaluationModel") {
                Do(Action.stay) {
                    Assign(state.limit, to: state.limit)
                    Assign(state.chosen, to: state.chosen)
                }
            }
            mixedInitialEvaluationModel
            let mixedInitial = Validation(label: "Mixed initial") {}.checkingDeadlock(false)
            mixedInitial
        }
    }
}

@TLAModel
enum RandomSubsetFailureOrderModel {
    struct State {
        var limit: Int = -1
        var zero: Int = 0
        var chosen: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case stay
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                chosen: .oneOf(RandomSubset(
                    upTo: State.initial(\.limit), from: SetExpr<Int>.literal(1 / State.initial(\.zero))
                )))
            Extends(.randomization)
            let randomSubsetFailureOrderModel = Algorithm(label: "RandomSubsetFailureOrderModel") {
                Do(Action.stay) {
                    Assign(state.limit, to: state.limit)
                    Assign(state.zero, to: state.zero)
                    Assign(state.chosen, to: state.chosen)
                }
            }
            randomSubsetFailureOrderModel
        }
    }
}
