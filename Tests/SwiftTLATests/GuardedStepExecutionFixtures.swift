import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum GuardedAlgorithm {
    struct State {
        var ready: Int
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case choose
        case finish
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GuardedAlgorithm") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                ready: .oneOf(IntRange(0, through: 1)))
            let guardedAlgorithm = Algorithm(label: "GuardedAlgorithm") {
                Do(Action.choose, when: state.ready == 1) {
                    Assign(state.value, to: 1 / state.ready)
                    Choose(1...2) { choice in Assign(state.value, to: state.value * choice) }
                    Goto(Action.finish)
                }
                Do(Action.finish) { Stop() }
            }
            guardedAlgorithm
        }
    }
}

@TLAModel
enum GuardedProcesses {
    enum Node: String, CaseIterable, FiniteTLAValueDomain { case first, second }
    enum Step: String, CaseIterable { case enter, prepare, body, finish }
    enum Routine: String, CaseIterable { case choose }

    struct State {
        var entryReady: Int
        var bodyReady: Int
        var value = 0
    }
    enum Action: Hashable, Sendable {
        case enter(process: Node), finish(process: Node)
        case procedure_choose_prepare(process: Node), procedure_choose_body(process: Node)
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GuardedProcesses") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope, entryReady: .oneOf(IntRange(0, through: 1)), bodyReady: .oneOf(IntRange(0, through: 1)))
            let guardedProcesses = Algorithm(label: "GuardedProcesses") {
                let entryReady = state.entryReady
                let bodyReady = state.bodyReady
                let value = state.value
                Procedure(Routine.choose, parameters: Int.self) { divisor in
                    While(Step.prepare, divisor > 0 && value == 1) {
                        Assert(divisor > 0 && value == 1)
                        Assign(value, to: 3)
                    }
                    Do(Step.body, when: divisor > 0) {
                        Assign(value, to: 1 / divisor)
                        Choose(0...2) { choice in
                            Assign(value, to: value * choice)
                            Guard(value > 0)
                        }
                        Return()
                    }
                }
                Each(Node.all) { _ in
                    Do(Step.enter, when: entryReady == 1) {
                        Assign(value, to: 1 / entryReady)
                        Choose(0...1) { choice in
                            Assign(value, to: value * choice)
                            Guard(value == 1)
                        }
                        Call(Routine.choose, with: bodyReady.expr)
                    }
                    Do(Step.finish) { Stop() }
                }
            }
            guardedProcesses
        }
    }
}

@TLAModel
enum CheckedGuardOverflow {
    struct State {
        var count: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CheckedGuardOverflow") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                count: .oneOf(Set<Int>([1, 9_223_372_036_854_775_807])))
            let algorithm = Algorithm(label: "CheckedGuardOverflow") {
                Do(Action.advance) {
                    Guard(state.count + 1 > 0)
                    Assign(state.count, to: 0)
                }
            }
            algorithm
        }
    }
}

@TLAModel
enum PrioritizedStep {
    struct State {
        var input: Int
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case select
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "PrioritizedStep") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                input: .oneOf(IntRange(0, through: 3)))

            Do(Action.select) {
                If(state.input == 0) { state.value.set(10) }
                    .ElseIf(6 / state.input >= 3) { state.value.set(20) }
                    .ElseIf(state.input <= 2) { state.value.set(30) }
                    else: { state.value.set(40) }
                Guard(state.value != 40)
            }
        }
    }
}
