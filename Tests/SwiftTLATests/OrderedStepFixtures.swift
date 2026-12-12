import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum OrderedAlgorithmCopyProofModel {
    struct State {
        var first: Int = 1
        var second: Int = 2
    }

    enum Action: String, CaseIterable, Sendable {
        case copy
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "OrderedAlgorithmCopyProofModel") { state in
            let algorithm = Algorithm(label: "OrderedAlgorithmCopyProofModel") {
                While(Action.copy, true) {
                    Assign(state.first, to: state.second)
                    Assign(state.second, to: state.first)
                }
            }
            algorithm
        }
    }
}

@TLAModel
enum SequentialCopyProofModel {
    struct State {
        var first: Int = 1
        var second: Int = 2
    }

    enum Action: String, CaseIterable, Sendable {
        case copy
        case finish
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SequentialCopyProofModel") { state in
            let algorithm = Algorithm(label: "SequentialCopyProofModel") {
                Do(Action.copy) {
                    Assign(state.first, to: state.second)
                    Assign(state.second, to: state.first)
                }
                Do(Action.finish) {
                    Assign(state.first, to: 1)
                    Assign(state.second, to: 2)
                }
            }
            algorithm
        }
    }
}

@TLAModel
enum SequentialDependentIntInitialProofModel {
    struct State {
        var first: Int = 1
        var second: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SequentialDependentIntInitialProofModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                second: .value((State.initial(\.first) + 2) + 1))
            let algorithm = Algorithm {
                Do(Action.advance) {
                    Assign(state.first, to: state.second + 1)
                }
            }
            algorithm
        }
    }
}

@TLAModel
enum OrderedCopyModel {
    struct State {
        var x: Int = 1
        var y: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case copy
        case repeatWrites
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "OrderedCopy") { state in
            // Independent steps: their writes compose in order. A step of an Algorithm is a PlusCal
            // label, which assigns each variable at most once.
            Do(Action.copy, when: state.x == 1) {
                Assign(state.x, to: state.x + 1)
                Assign(state.y, to: state.x)
            }
            Do(Action.repeatWrites, when: state.x == 2) {
                state.x += 1
                state.x += 1
            }
        }
    }
}

@TLAModel
enum EqualWriteReadModel {
    struct State {
        var source: Int = 0
        var earlier: Int = 0
        var later: Int = 0
    }

    enum Action: String, CaseIterable, Sendable { case copy }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.copy) {
                Assign(state.source, to: 7)
                Assign(state.earlier, to: state.source)
                Assign(state.source, to: 7)
                Assign(state.later, to: state.source)
            }
        }
    }
}

@TLAModel
enum NestedAdditionOverflowModel {
    struct State {
        var count: Int = 9_223_372_036_854_775_806
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "NestedAdditionOverflow") { state in
            let algorithm = Algorithm(label: "NestedAdditionOverflow") {
                Do(Action.advance) {
                    Assign(state.count, to: (state.count + 1) + 1)
                }
            }
            algorithm
        }
    }
}

@TLAModel
enum OrderedGuardModel {
    struct State {
        var value: Int = 0
        var copied: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case choose
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "OrderedGuard") { state in
            // Independent steps: their writes compose in order. A step of an Algorithm is a PlusCal
            // label, which assigns each variable at most once.
            Do(Action.choose) {
                Assign(state.value, to: 1)
                Choose(1...2) { candidate in
                    Guard(candidate > state.value)
                    Assign(state.value, to: candidate)
                }
                Assign(state.copied, to: state.value)
            }
        }
    }
}

@TLAModel
enum OrderedBlockedModel {
    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "OrderedBlocked") { state in
            // Independent steps: their writes compose in order. A step of an Algorithm is a PlusCal
            // label, which assigns each variable at most once.
            Do(Action.advance) {
                Assign(state.value, to: 1)
                Guard(state.value == 0)
                Assign(state.value, to: 2)
            }
        }
    }
}

@TLAModel
enum OrderedAssertionModel {
    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "OrderedAssertion") { state in
            let orderedAssertion = Algorithm(label: "OrderedAssertion") {
                Do(Action.advance) {
                    Assign(state.value, to: 1)
                    Assert(state.value == 1)
                }
            }
            orderedAssertion
        }
    }
}

@TLAModel
enum FailingAssertionModel {
    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case check
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "FailingAssertion") { state in
            let algorithm = Algorithm(label: "Check") {
                Do(Action.check) {
                    Assert(state.value == 1)
                    Stop()
                }
            }
            algorithm
        }
    }
}

@TLAModel
enum SavedStepValueModel {
    struct State {
        var count: Int = 1
        var copied: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SavedStepValue") { state in
            // Independent steps: their writes compose in order. A step of an Algorithm is a PlusCal
            // label, which assigns each variable at most once.
            Do(Action.advance) {
                Assign(state.count, to: 2)
                let saved: Expr<Int> = state.count.expr
                Assign(state.count, to: 3)
                If(state.count == 3) {
                    let saved = saved + 1
                    Assign(state.count, to: 4)
                    Assign(state.copied, to: saved)
                } else: {
                    Assign(state.copied, to: -1)
                }
                Assert(saved == 2)
            }
        }
    }
}
