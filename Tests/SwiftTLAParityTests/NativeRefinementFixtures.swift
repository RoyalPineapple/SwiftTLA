import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum NativeRefinementCounter {
    struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "NativeRefinementCounter") { state in
            let abstract = TLASpec("AbstractPairCounter") {
                let value = Var<Pair<Int, Int>>("value")
                Variable(value, Pair<Int, Int>.literal(0, 0))
                SwiftTLA.Action("advance") {
                    value.becomes(Pair<Int, Int>.literal(value.first() + 1, 0)).when(value.first() < 2)
                }
                Constraint(value.first() < 1)
            }

            SwiftTLA.Action("advance") { state.count.becomes(state.count + 1).when(state.count < 4) }
            let instance = Instance("Counter", of: abstract)
            instance
            let Refines = Refinement(instance: instance,
                mappings: [.init(Var<Pair<Int, Int>>("value"), from: Pair<Int, Int>.literal(state.count / 2, 0))])
            Refines
        }
    }
}

@TLAModel
enum InvalidNativeRefinement {
    struct State {
        var count: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "InvalidNativeRefinement") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                count: .oneOf(IntRange(0, through: 1)))
            let abstract = TLASpec("AbstractCounter") {
                let value = Var<Int>("value")
                Variable(value, 0)
                SwiftTLA.Action("advance") { value.becomes(value + 1).when(value < 2) }
            }

            Invariant("BelowTwo") { state.count < 2 }
            Eventually("ReachesFour", state.count == 4)
            SwiftTLA.Action("advance") { state.count.becomes(state.count + 2).when(state.count < 2) }
            let instance = Instance("Counter", of: abstract)
            instance
            let Refines = Refinement(instance: instance, mappings: [.init(Var<Int>("value"), from: state.count)])
            Refines
        }
    }
}

@TLAModel
enum FairNativeRefinement {
    struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "FairNativeRefinement") { state in
            let abstract = TLASpec("FairAbstractCounter") {
                let value = Var<Int>("value")
                Variable(value, 0)
                SwiftTLA.Action("advance") { value.becomes(value + 1).when(value < 2) }
                WeakFairnessNext()
            }

            SwiftTLA.Action("advance") { state.count.becomes(state.count + 1).when(state.count < 2) }
            let instance = Instance("Counter", of: abstract)
            instance
            let Refines = Refinement(instance: instance, mappings: [.init(Var<Int>("value"), from: state.count)])
            Refines
        }
    }
}

@TLAModel
enum FairConcreteRefinement {
    struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "FairConcreteRefinement") { state in
            let abstract = TLASpec("FairAbstractCounter") {
                let value = Var<Int>("value")
                Variable(value, 0)
                SwiftTLA.Action("advance") { value.becomes(value + 1).when(value < 2) }
                WeakFairnessNext()
            }

            SwiftTLA.Action("advance") { state.count.becomes(state.count + 1).when(state.count < 2) }
            WeakFairnessNext()
            let instance = Instance("Counter", of: abstract)
            instance
            let Refines = Refinement(instance: instance, mappings: [.init(Var<Int>("value"), from: state.count)])
            Refines
        }
    }
}

@TLAModel
enum StoppedConcreteRefinement {
    struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "StoppedConcreteRefinement") { state in
            let abstract = TLASpec("FairAbstractCounter") {
                let value = Var<Int>("value")
                Variable(value, 0)
                SwiftTLA.Action("advance") { value.becomes(value + 1).when(value < 2) }
                WeakFairnessNext()
            }

            SwiftTLA.Action("advance") { state.count.becomes(state.count + 1).when(state.count < 1) }
            WeakFairnessNext()
            let instance = Instance("Counter", of: abstract)
            instance
            let Refines = Refinement(instance: instance, mappings: [.init(Var<Int>("value"), from: state.count)])
            Refines
        }
    }
}

@TLAModel
enum EnablednessNativeRefinement {
    struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case ready
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "EnablednessNativeRefinement") { state in
            let abstract = TLASpec("EnablednessAbstract") {
                let enabled = Var<Bool>("enabled")
                Variable(enabled, true)
                SwiftTLA.Action("advance") { enabled.becomes(false).when(enabled) }
                WeakFairnessNext()
            }

            let ready = SwiftTLA.Action("ready") {
                state.count.becomes(state.count + 1).when(state.count < 1)
            }
            let advance = SwiftTLA.Action("advance") {
                StateExpr.enabled(ready) && state.count.becomes(state.count + 1)
            }
            ready
            advance
            WeakFairnessNext()
            let instance = Instance("Counter", of: abstract)
            instance
            let Refines = Refinement(instance: instance, mappings: [
                .init(Var<Bool>("enabled"), from: StateExpr.enabled(advance))
            ])
            Refines
        }
    }
}

@TLAModel
enum RejectedAbstractAssumptionRefinement {
    struct State { var count = 0 }
    enum Action: Hashable, Sendable {}

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "RejectedAbstractAssumptionRefinement") { state in
            let abstract = TLASpec("RejectedAbstractAssumption") {
                let value = Var<Int>("value")
                Variable(value, 0)
                Assume(false)
            }
            let instance = Instance("Counter", of: abstract)
            instance
            let Refines = Refinement(instance: instance, mappings: [.init(Var<Int>("value"), from: state.count)])
            Refines
        }
    }
}

@TLAModel
enum RejectedConcreteAssumptionRefinement {
    struct State { var count = 0 }
    enum Action: Hashable, Sendable {}

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "RejectedConcreteAssumptionRefinement") { state in
            let abstract = TLASpec("UnrestrictedAbstract") {
                let value = Var<Int>("value")
                Variable(value, 0)
            }
            Assume(false)
            let instance = Instance("Counter", of: abstract)
            instance
            let Refines = Refinement(instance: instance, mappings: [.init(Var<Int>("value"), from: state.count)])
            Refines
        }
    }
}
