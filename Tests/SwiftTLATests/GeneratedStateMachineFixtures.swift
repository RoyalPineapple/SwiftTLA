@testable import SwiftTLAModelExpansion
import Foundation
import Testing
@testable import SwiftTLA
import SwiftTLAMacros
import SwiftParser
import SwiftSyntax

@TLAModel
enum SanitizedActionModel {
    static var spec: TLASpec {
        #spec("SanitizedActionModel") {
            let value = Var<Int>("value")
            Variable(value, 0)
            SwiftTLA.Action("procedure.work.enter") { value.becomes(1) }
            SwiftTLA.Action("procedure_work_enter") { value.becomes(2) }
            SwiftTLA.Action("step-2") { value.becomes(3) }
            SwiftTLA.Action("Terminating") { value.becomes(4) }
        }
    }
}

@TLAModel
enum InvocationNamedActionModel {
    static var spec: TLASpec {
        #spec("InvocationNamedActionModel") {
            let value = Var<Int>("value")
            Variable(value, 0)
            SwiftTLA.Action("toInvocation") { value.becomes(1) }
        }
    }
}

@TLAModel
enum GeneratedAlgorithmCounter {

    enum Node: String, CaseIterable, FiniteTLAValueDomain {
        case left
        case right

        static var defaultValue: Self { .left }
        static let finiteValues = allCases
        var tlaValue: TLAValue { .string(rawValue) }
    }

    struct State {
        var count: Int = 0
    }

    enum Action: Hashable, Sendable {
        case increment(process: Node)
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedAlgorithmCounter") { state in
            let generatedAlgorithmCounter = Algorithm(label: "GeneratedAlgorithmCounter") {
                Each(Node.all, fairness: .weak) { _ in
                    While(Action.Label.increment, state.count < 2) {
                        Guard(state.count < 2)
                        Assert(state.count >= 0)
                        Assign(state.count, to: state.count + 1)
                    }
                }
            }
            generatedAlgorithmCounter
        }
    }
}

@TLAModel
enum SeededCounterMachine {
    struct State {
        var value: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SeededCounterMachine") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                value: .oneOf(IntRange(0, through: 2)))
            let seededCounterMachine = Algorithm(label: "SeededCounterMachine") {
                While(Action.advance, true) {
                    Either {
                        Guard(state.value < 2)
                        Assign(state.value, to: state.value + 1)
                    } or: {
                        Guard(state.value == 2)
                        Assign(state.value, to: 0)
                    }
                }
            }
            seededCounterMachine
        }
    }
}

@TLAModel
enum GeneratedRestrictedProcessDomain {

    enum Member: Int, CaseIterable, FiniteTLAValueDomain {
        case worker = 1

        static var defaultValue: Self { .worker }
        static let finiteValues = allCases
        var tlaValue: TLAValue { .int(rawValue) }
    }

    struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case increment
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedRestrictedProcessDomain") { state in
            let generatedRestrictedProcessDomain = Algorithm(label: "GeneratedRestrictedProcessDomain") {
                Each(Member.all) { _ in
                    Do(Action.increment) {
                        Assign(state.count, to: state.count + 1)
                    }
                }
            }
            generatedRestrictedProcessDomain
        }
    }
}

@TLAModel
enum GeneratedSequentialCounter {
    struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case increment
        case finish
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedSequentialCounter") { state in
            let generatedSequentialCounter = Algorithm(label: "GeneratedSequentialCounter") {
                Do(Action.increment) {
                    Let(state.count + 1) { nextCount in
                        Assign(state.count, to: nextCount.expr)
                    }
                }
                Do(Action.finish) {
                    Stop()
                }
            }
            generatedSequentialCounter
        }
    }
}

@TLAModel
enum GeneratedSavedValueSwap {
    struct State {
        var left: Int = 1
        var right: Int = 2
    }

    enum Action: String, CaseIterable, Sendable {
        case swap
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedSavedValueSwap") { state in
            let generatedSavedValueSwap = Algorithm(label: "GeneratedSavedValueSwap") {
                Do(Action.swap) {
                    let originalLeft = state.left
                    Assign(state.left, to: state.right)
                    Assign(state.right, to: originalLeft)
                }
            }
            generatedSavedValueSwap
        }
    }
}

@TLAModel
enum GeneratedPairPattern {
    struct State {
        var selected: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case choose
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedPairPattern") { state in
            let generatedPairPattern = Algorithm(label: "GeneratedPairPattern") {
                Do(Action.choose) {
                    With(SetExpr<Pair<Int, Bool>>.literal(
                        Pair(first: 1, second: true),
                        Pair(first: 2, second: false)
                    )) { number, flag in
                        Assert((number.expr == 1) || !flag.expr)
                        Assign(state.selected, to: number.expr)
                    }
                }
            }
            generatedPairPattern
        }
    }
}

@TLAModel
enum GeneratedDuplicateSuccessor {
    struct State {
        var selected: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case choose
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedDuplicateSuccessor") { state in
            let generatedDuplicateSuccessor = Algorithm(label: "GeneratedDuplicateSuccessor") {
                Do(Action.choose) {
                    With(SetExpr<Int>.literal(1, 2)) { _ in
                        Assign(state.selected, to: 1)
                    }
                }
            }
            generatedDuplicateSuccessor
        }
    }
}

@TLAModel
enum GeneratedRangeInitializedAlgorithm {

    enum Node: String, CaseIterable, FiniteTLAValueDomain {
        case clock

        static var defaultValue: Self { .clock }
        static let finiteValues = allCases
        var tlaValue: TLAValue { .string(rawValue) }
    }

    struct State {
        var hour: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedRangeInitializedAlgorithm") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                hour: .oneOf(IntRange(1, through: 3)))
            let generatedRangeInitializedAlgorithm = Algorithm(label: "GeneratedRangeInitializedAlgorithm") {
                Each(Node.all) { _ in
                    Do(Action.advance, when: state.hour < 3) {
                        Assign(state.hour, to: state.hour + 1)
                    }
                }
            }
            generatedRangeInitializedAlgorithm
        }
    }
}

@TLAModel
enum GeneratedIntegerChoiceAlgorithm {

    enum Node: String, CaseIterable, FiniteTLAValueDomain {
        case only

        static var defaultValue: Self { .only }
        static let finiteValues = allCases
        var tlaValue: TLAValue { .string(rawValue) }
    }

    struct State {
        var selected: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case choose
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedIntegerChoice") { state in
            let generatedIntegerChoice = Algorithm(label: "GeneratedIntegerChoice") {
                Each(Node.all) { _ in
                    Do(Action.choose) {
                        Choose(1...3) { choice in
                            Assign(state.selected, to: choice.expr)
                        }
                    }
                }
            }
            generatedIntegerChoice
        }
    }
}

@TLAModel
enum GeneratedProcessLocalInvariant {
    enum Node: String, CaseIterable, FiniteTLAValueDomain {
        case left
        case right

        static var defaultValue: Self { .left }
        static let finiteValues = allCases
        var tlaValue: TLAValue { .string(rawValue) }
    }

    enum Label: String, CaseIterable {
        case receive
    }

    static var spec: TLASpec {
        #spec("GeneratedProcessLocalInvariant") {
            let generatedProcessLocalInvariant = Algorithm(label: "GeneratedProcessLocalInvariant") {
                Each(Node.all, scoped: { selfID, process in
                    let count = process.localVar(_name: "count", initial: 0)
                    Do(Label.receive) {
                        Skip()
                    }
                    Invariant("LocalCount") { count == 0 }
                    Invariant("ControlLocation") {
                        At(Label.receive, selfID) || Finished(selfID)
                    }
                })
            }
            generatedProcessLocalInvariant
        }
    }
}

@TLAModel
enum GeneratedDependentInitialAlgorithm {
    enum Node: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case left
        case right

        static var defaultValue: Self { .left }
        static let finiteValues = allCases
        var tlaValue: TLAValue { .string(rawValue) }
    }

    enum Phase: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case active
        case inactive

        static var defaultValue: Self { .active }
        static let finiteValues = allCases
        var tlaValue: TLAValue { .string(rawValue) }
    }

    struct State {
        var seed: Bool
        var mirrors: FormalDictionary<Node, Phase>
    }
    enum Action: Hashable, Sendable { case stop(process: Node), Terminating }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedDependentInitialAlgorithm") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                seed: .oneOf(Set<Bool>([false, true])),
                mirrors: .value(FormalDictionary<Node, Phase>.mapping(over: Node.all) { node in
                    If(node == Node.left && State.initial(\.seed) == true, then: Phase.active, else: Phase.inactive)
                }))
            let generatedDependentInitialAlgorithm = Algorithm(label: "GeneratedDependentInitialAlgorithm") {
                Each(Node.all) { _ in
                    Do(Action.Label.stop) {
                        state.mirrors.set(state.mirrors)
                        Stop()
                    }
                }
            }
            generatedDependentInitialAlgorithm
        }
    }
}

@TLAModel
enum GeneratedAlgorithmMachine {
    enum Step: String, CaseIterable { case tick }

    struct State { var pc = 1 }
    enum Action: String, CaseIterable, Sendable { case tick, Terminating }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedAlgorithmMachine") { state in
            let generatedAlgorithmMachine = Algorithm(label: "GeneratedAlgorithmMachine") {
                let count = state.pc
                Do(Step.tick) {
                    If(count < 12) {
                        Assign(count, to: count + 1)
                    } else: {
                        Assign(count, to: 1)
                    }
                }
                Invariant("valid") { count >= 1 && count <= 12 }
            }
            generatedAlgorithmMachine
        }
    }
}

@TLAModel
enum SingleParameterActionMachine {
    static var spec: TLASpec {
        #spec("SingleParameterActionMachine") {
            let value = Var<Int>("value")
            Variable(value, 0)
            SwiftTLA.Action("select", parameters: [ActionParameter("choice", values: [1, 2])]) {
                value.becomes(1)
            }
        }
    }

}

@TLAModel
enum ThreeParameterActionMachine {
    static var spec: TLASpec {
        #spec("ThreeParameterActionMachine") {
            let value = Var<Int>("value")
            Variable(value, 0)
            SwiftTLA.Action("transfer", parameters: [
                ActionParameter("source", values: [1, 2]),
                ActionParameter("destination", values: [10, 20]),
                ActionParameter("amount", values: [100, 200])
            ]) {
                value.becomes(1)
            }
        }
    }

}

@TLAModel
enum EndToEndThreeParameterActionMachine {
    static var spec: TLASpec {
        #spec("EndToEndThreeParameterActionMachine") {
            let value = Var<Int>("value")
            let source = Expr<Int>(.variable("source"))
            let destination = Expr<Int>(.variable("destination"))
            let amount = Expr<Int>(.variable("amount"))
            Variable(value, 0)
            SwiftTLA.Action("transfer", parameters: [
                ActionParameter("source", values: [1, 2]),
                ActionParameter("destination", values: [10, 20]),
                ActionParameter("amount", values: [100, 200])
            ]) {
                value.becomes(source + destination + amount)
            }
        }
    }
}

@TLAModel
enum NestedComposedCounter {
    static var spec: TLASpec {
        #spec("NestedComposedCounter") {
            let count = Var<Int>("count")
            Variable(count, 0)
            SwiftTLA.Action("advance") { count.becomes(count + 1).when(count < 2) }
        }
    }

}
