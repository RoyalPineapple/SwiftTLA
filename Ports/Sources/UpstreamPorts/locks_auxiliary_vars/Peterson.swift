// Two processes use flags and a turn variable to coordinate entry to a critical section.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/locks_auxiliary_vars/Peterson.tla

import SwiftTLA
import SwiftTLAMacros

/// Peterson's two-process mutual-exclusion algorithm from the upstream
/// PlusCal auxiliary-variables collection.
@TLAModel(refinementTarget: true)
package enum PetersonModel {
    package enum Process: Int, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case one = 1
        case two = 2

        package static var defaultValue: Self { .one }
        package static let finiteValues = allCases

        package var tlaValue: TLAValue { .int(rawValue) }
    }

    package struct State {
        @TLAName("c") package var interested: FormalDictionary<Process, Bool>
        package var turn: Process
    }

    package enum Action: Hashable, Sendable {
        @TLAName("a0") case noncriticalSection(process: Process)
        @TLAName("a1") case raiseInterestFlag(process: Process)
        @TLAName("a2") case giveOtherProcessPriority(process: Process)
        @TLAName("a3") case awaitPermissionToEnter(process: Process)
        @TLAName("cs") case criticalSection(process: Process)
        @TLAName("a4") case clearInterestFlag(process: Process)
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "Peterson") { (scope: SpecificationScope) in
            Extends(.integers)
            let state = State.initially(in: scope,
                interested: .value(FormalDictionary<Process, Bool>.mapping(over: Process.all) { _ in false }),
                turn: .value(Process.one))
            Algorithm("Peterson") {
                Each(Process.all) { process in
                    Do(Action.Label.noncriticalSection) {
                        Skip()
                    }
                    Do(Action.Label.raiseInterestFlag) {
                        state.interested[process].set(true)
                    }
                    Do(Action.Label.giveOtherProcessPriority) {
                        state.turn.set(If(
                            process == .one,
                            then: Process.two,
                            else: Process.one
                        ))
                    }
                    Do(Action.Label.awaitPermissionToEnter) {
                        Let(If(
                                process == .one,
                                then: Process.two,
                                else: Process.one
                            )) { other in
                            Guard(state.interested[other] == false || state.turn == process)
                        }
                    }
                    Do(Action.Label.criticalSection) {
                        Skip()
                    }
                    Do(Action.Label.clearInterestFlag) {
                        state.interested[process].set(false)
                        Goto(Action.Label.noncriticalSection)
                    }
                }

                Invariant("TypeOK") {
                    Process.all.contains(state.turn)
                    Process.all.allSatisfy { process in
                        (state.interested[process] == false || state.interested[process] == true)
                            && process.isAt(anyOf: Action.Label.noncriticalSection, .raiseInterestFlag, .giveOtherProcessPriority, .awaitPermissionToEnter, .criticalSection, .clearInterestFlag)
                    }
                }

                let holders = Process.all.filter { process in process.isAt(anyOf: Action.Label.criticalSection, .clearInterestFlag) }
                Invariant("Inv") {
                    Process.all.allSatisfy { process in
                        state.interested[process] == process.isAt(anyOf: Action.Label.giveOtherProcessPriority, .awaitPermissionToEnter, .criticalSection, .clearInterestFlag)
                    }
                    Process.all.allSatisfy { process in
                        !process.isAt(anyOf: Action.Label.criticalSection, .clearInterestFlag) || state.turn == process
                            || If(process == .one, then: Process.two, else: Process.one)
                                .isAt(anyOf: Action.Label.noncriticalSection, .raiseInterestFlag, .giveOtherProcessPriority)
                    }
                    holders.count <= 1
                }
            }
            let L = Instance(of: LockModel.Machine.self) {}
            let lockPC = Dictionary<Process, String>.mapping(over: Process.all) { process in
                If(process.isAt(anyOf: Action.Label.noncriticalSection), then: "l0", else:
                    If(process.isAt(anyOf: Action.Label.raiseInterestFlag, .giveOtherProcessPriority, .awaitPermissionToEnter), then: "l1", else:
                        If(process.isAt(anyOf: Action.Label.criticalSection), then: "cs", else: "l2")))
            }
            let held = Process.all.contains { process in process.isAt(anyOf: Action.Label.criticalSection, .clearInterestFlag) }
            Refinement("LSpec", instance: L) {
                Map(\.lock, from: If(held, then: 0, else: 1))
                Map(\.pc, projecting: lockPC)
            }
        }
    }
}

package enum PetersonChecks {
    package typealias Run = PetersonModel.Machine.ValidationScenario

    package static let safety = Run.run("safety",
        label: "PetersonSafety",
        checking: [.TypeOK, .Inv])

    package static let published = Run.run("published",
        label: "Peterson",
        checking: [.TypeOK, .Inv, .LSpec])

    package static let scenarios = [safety, published]
}
