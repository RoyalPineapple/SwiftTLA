import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum ProcessFairnessExemptionModel: Sendable {
    enum Step: String, CaseIterable { case ncs, cs, missing }

    struct State { var entered = false }
    enum Action: String, CaseIterable, Sendable { case ncs, cs, Terminating }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ProcessFairnessExemption") { state in
            let entered = state.entered
            Temporal("Entered", .eventually(entered))
            let processFairnessExemption = Algorithm(label: "ProcessFairnessExemption") {
                Each(Set<Int>([0]), fairness: .weak(excluding: [Step.ncs])) { member in
                    While(Step.ncs, true) { Goto(Step.cs) }
                    Do(Step.cs) {
                        Assign(entered, to: member == 0)
                        Goto(Step.ncs)
                    }
                }
            }
            processFairnessExemption
        }
    }
}

@TLAModel
enum ProcessFairnessGroupModel: Sendable {
    struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case first
        case second
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ProcessFairnessGroup") { state in
            let processFairnessGroup = Algorithm(label: "ProcessFairnessGroup") {
                Each(Set<Int>([0]), fairness: .weak) { _ in
                    Do(Action.first) { Assign(state.count, to: state.count + 1) }
                    Do(Action.second) {
                        Assign(state.count, to: state.count + 1)
                        Goto(Action.first)
                    }
                }
            }
            processFairnessGroup
        }
    }
}

@TLAModel
enum ScenarioFairnessSelectionModel: Sendable {
    struct State {
        var entered: Bool = false
    }

    enum Action: String, CaseIterable, Sendable {
        case ncs
        case cs
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ScenarioFairnessSelection") { state in
            let algorithm = Algorithm(label: "ScenarioFairnessSelection") {
                Each(Set<Int>([0]), fairness: .weak) { _ in
                    Do(Action.ncs) { Goto(Action.cs) }
                    Do(Action.cs) {
                        Assign(state.entered, to: true)
                        Goto(Action.ncs)
                    }
                }
            }
            algorithm
            let Entered = Temporal(.eventually(state.entered))
            let mayWait = FairnessProfile(excluding: [Action.ncs])
            mayWait
            let strict = Validation {}.checking(only: [Entered]).checkingDeadlock(false)
            strict
            let relaxed = Validation {}.usingFairness(mayWait).checking(only: [Entered])
                .checkingDeadlock(false).expect(Entered, .violated)
            relaxed
        }
    }
}

@TLAModel
enum WaitingLockModel {
    struct State {
        var bobOwns: Bool = false
    }

    enum Action: String, CaseIterable, Sendable {
        case grantBob
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Algorithm("serveWaitingClient") {
                Each(Set<Int>([0]), fairness: .weak) { _ in
                    Do(Action.grantBob, when: !state.bobOwns) {
                        state.bobOwns.set(true)
                        Goto(Action.grantBob)
                    }
                }
            }
            let eventuallyOwns = Temporal(.eventually(state.bobOwns))
            let noGrantAssumption = FairnessProfile(excluding: [Action.grantBob])
            noGrantAssumption
            Validation("weakGrant") {}.checking(only: [eventuallyOwns]).checkingDeadlock(false)
            Validation("noFairness") {}.usingFairness(noGrantAssumption)
                .checking(only: [eventuallyOwns]).checkingDeadlock(false)
        }
    }
}
