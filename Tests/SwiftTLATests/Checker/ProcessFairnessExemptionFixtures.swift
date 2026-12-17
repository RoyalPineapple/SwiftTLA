import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum ProcessFairnessExemptionModel: Sendable {
    enum Step: String, CaseIterable { case ncs, cs, missing }

    @_FixtureState struct State { var entered = false }
    enum Action: String, CaseIterable, Sendable { case ncs, cs, Terminating }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ProcessFairnessExemption") { state in
            let entered = state.entered
            Temporal("Entered", .eventually(entered))
            Algorithm("processFairnessExemption", label: "ProcessFairnessExemption") {
                Each(Set<Int>([0]), fairness: .weak(excluding: [Step.ncs])) { member in
                    While(Step.ncs, true) { Goto(Step.cs) }
                    Do(Step.cs) {
                        Assign(entered, to: member == 0)
                        Goto(Step.ncs)
                    }
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum ProcessFairnessGroupModel: Sendable {
    @_FixtureState struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case first
        case second
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ProcessFairnessGroup") { state in
            Algorithm("processFairnessGroup", label: "ProcessFairnessGroup") {
                Each(Set<Int>([0]), fairness: .weak) { _ in
                    Do(Action.first) { Assign(state.count, to: state.count + 1) }
                    Do(Action.second) {
                        Assign(state.count, to: state.count + 1)
                        Goto(Action.first)
                    }
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum ScenarioFairnessSelectionModel: Sendable {
    @_FixtureState struct State {
        var entered: Bool = false
    }

    enum Action: String, CaseIterable, Sendable {
        case ncs
        case cs
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ScenarioFairnessSelection") { state in
            Algorithm("algorithm", label: "ScenarioFairnessSelection") {
                Each(Set<Int>([0]), fairness: .weak) { _ in
                    Do(Action.ncs) { Goto(Action.cs) }
                    Do(Action.cs) {
                        Assign(state.entered, to: true)
                        Goto(Action.ncs)
                    }
                }
            }
            let Entered = Temporal(.eventually(state.entered))
            let mayWait = FairnessProfile(excluding: [Action.ncs])
            let noTurns = FairnessProfile(excluding: [Action.ncs, Action.cs])
            Validation("strict") {}.checking(only: [Entered]).checkingDeadlock(false)
            Validation("relaxed") {}.usingFairness(mayWait).checking(only: [Entered])
                .checkingDeadlock(false).expect(Entered, .violated)
            Validation("noFairness") {}.usingFairness(noTurns).checking(only: [Entered])
                .checkingDeadlock(false).expect(Entered, .violated)
        }
    }
}

@TLAModel(.fixture)
enum WaitingLockModel {
    @_FixtureState struct State {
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
            Validation("weakGrant") {}.checking(only: [eventuallyOwns]).checkingDeadlock(false)
            Validation("noFairness") {}.usingFairness(noGrantAssumption)
                .checking(only: [eventuallyOwns]).checkingDeadlock(false)
        }
    }
}
