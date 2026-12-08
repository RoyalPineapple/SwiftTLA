// Two gates and a shared counter implement a reusable barrier for a group of processes.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/barriers/Barriers.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum BarriersModel {
    package struct Configuration: Sendable {
        @TLAName("N") package let processCount: Int
    }

    package struct State {
        @TLAName("gate_2") package var secondGatePermits = 0
        package var lock = 1
        @TLAName("gate_1") package var firstGatePermits = 0
        @TLAName("rdv") package var arrivalCount = 0
    }

    package enum Action: Hashable, Sendable {
        @TLAName("a0") case startBarrierRound(process: Int)
        @TLAName("a1") case lockForArrival(process: Int)
        @TLAName("a2") case countArrival(process: Int)
        @TLAName("a3") case checkForLastArrival(process: Int)
        @TLAName("a4") case openFirstGate(process: Int)
        @TLAName("a5") case unlockAfterArrival(process: Int)
        @TLAName("a6") case passFirstGate(process: Int)
        @TLAName("a7") case lockForDeparture(process: Int)
        @TLAName("a8") case countDeparture(process: Int)
        @TLAName("a9") case checkForLastDeparture(process: Int)
        @TLAName("a10") case openSecondGate(process: Int)
        @TLAName("a11") case unlockAfterDeparture(process: Int)
        @TLAName("a12") case passSecondGate(process: Int)
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "Barriers") { state, config in
            Extends(.integers, .finiteSets)
            Assume(config.processCount > 0)
            let processes = IntRange(1, through: config.processCount)

            Algorithm("barriers") {

                Each(processes) { process in
                    Do(Action.Label.startBarrierRound) { Skip() }
                    Do(Action.Label.lockForArrival) {
                        Guard(state.lock == 1)
                        state.lock.set(0)
                    }
                    Do(Action.Label.countArrival) { state.arrivalCount += 1 }
                    Do(Action.Label.checkForLastArrival) {
                        If(state.arrivalCount == config.processCount) { Goto(Action.Label.openFirstGate) } else: { Goto(Action.Label.unlockAfterArrival) }
                    }
                    Do(Action.Label.openFirstGate) { state.firstGatePermits += config.processCount }
                    Do(Action.Label.unlockAfterArrival) { state.lock.set(1) }
                    Do(Action.Label.passFirstGate) {
                        Guard(state.firstGatePermits > 0)
                        state.firstGatePermits.set(state.firstGatePermits - 1)
                    }
                    Do(Action.Label.lockForDeparture) {
                        Guard(state.lock == 1)
                        state.lock.set(0)
                    }
                    Do(Action.Label.countDeparture) { state.arrivalCount.set(state.arrivalCount - 1) }
                    Do(Action.Label.checkForLastDeparture) {
                        If(state.arrivalCount == 0) { Goto(Action.Label.openSecondGate) } else: { Goto(Action.Label.unlockAfterDeparture) }
                    }
                    Do(Action.Label.openSecondGate) { state.secondGatePermits += config.processCount }
                    Do(Action.Label.unlockAfterDeparture) { state.lock.set(1) }
                    Do(Action.Label.passSecondGate) {
                        Guard(state.secondGatePermits > 0)
                        state.secondGatePermits.set(state.secondGatePermits - 1)
                        Goto(Action.Label.startBarrierRound)
                    }
                }

                Invariant("TypeOK") {
                    (0...1).contains(state.lock)
                    state.firstGatePermits >= 0
                    state.secondGatePermits >= 0
                    Int.all.contains(state.arrivalCount)
                    processes.allSatisfy { process in
                        process.isAt(anyOf:
                            Action.Label.startBarrierRound, .lockForArrival, .countArrival,
                            .checkForLastArrival, .openFirstGate, .unlockAfterArrival,
                            .passFirstGate, .lockForDeparture, .countDeparture,
                            .checkForLastDeparture, .openSecondGate, .unlockAfterDeparture,
                            .passSecondGate
                        )
                    }
                }
                let lockHolders = processes.filter { process in
                    process.isAt(anyOf:
                        Action.Label.countArrival, .checkForLastArrival, .openFirstGate,
                        .unlockAfterArrival, .countDeparture, .checkForLastDeparture,
                        .openSecondGate, .unlockAfterDeparture
                    )
                }
                Invariant("LockInv") {
                    lockHolders.count <= 1
                    lockHolders.isEmpty || state.lock == 0
                }
                let firstChamber = processes.filter { process in
                    process.isAt(anyOf:
                        Action.Label.startBarrierRound, .lockForArrival, .countArrival,
                        .checkForLastArrival, .openFirstGate, .unlockAfterArrival, .passFirstGate
                    )
                }
                let secondChamber = processes.filter { process in
                    process.isAt(anyOf:
                        Action.Label.lockForDeparture, .countDeparture, .checkForLastDeparture,
                        .openSecondGate, .unlockAfterDeparture, .passSecondGate
                    )
                }
                let enteringFirst = processes.contains { process in
                    process.isAt(anyOf:
                        Action.Label.startBarrierRound, .lockForArrival, .countArrival,
                        .checkForLastArrival, .openFirstGate
                    )
                }
                let enteringSecond = processes.contains { process in
                    process.isAt(anyOf:
                        Action.Label.lockForDeparture, .countDeparture, .checkForLastDeparture,
                        .openSecondGate
                    )
                }
                let arrivedProcesses = processes.filter { process in
                    process.isAt(anyOf:
                        Action.Label.checkForLastArrival, .openFirstGate, .unlockAfterArrival,
                        .passFirstGate, .lockForDeparture, .countDeparture
                    )
                }
                Invariant("Inv") {
                    IntRange(0, through: config.processCount).contains(state.firstGatePermits)
                    IntRange(0, through: config.processCount).contains(state.secondGatePermits)
                    state.arrivalCount == arrivedProcesses.count
                    state.firstGatePermits <= 0 || processes.contains { process in
                        process.isAt(anyOf: Action.Label.unlockAfterArrival, .passFirstGate)
                    }
                    state.secondGatePermits <= 0 || processes.contains { process in
                        process.isAt(anyOf: Action.Label.unlockAfterDeparture, .passSecondGate)
                    }
                    state.firstGatePermits == 0 || state.secondGatePermits == 0
                    !enteringFirst || !enteringSecond
                    state.firstGatePermits <= firstChamber.count
                    !enteringFirst || state.firstGatePermits == 0
                    processes.allSatisfy { process in
                        !process.isAt(anyOf: Action.Label.openFirstGate)
                            || (state.arrivalCount == config.processCount && processes.allSatisfy { other in
                                process == other || other.isAt(anyOf: Action.Label.passFirstGate)
                            })
                    }
                    state.secondGatePermits <= secondChamber.count
                    !enteringSecond || state.secondGatePermits == 0
                    processes.allSatisfy { process in
                        !process.isAt(anyOf: Action.Label.openSecondGate)
                            || (state.arrivalCount == 0 && processes.allSatisfy { other in
                                process == other || other.isAt(anyOf: Action.Label.passSecondGate)
                            })
                    }
                }
                Invariant("FlushInv") {
                    state.firstGatePermits <= 0 || state.firstGatePermits == firstChamber.count
                    state.secondGatePermits <= 0 || state.secondGatePermits == secondChamber.count
                }
            }
            let abstract = Instance(of: BarrierModel.Machine.self) { Bind(\.processCount, to: config.processCount) }
            let translatedPC = Dictionary<Int, String>.mapping(over: processes) { process in
                If(process.isAt(anyOf:
                    Action.Label.lockForArrival, .countArrival, .checkForLastArrival, .openFirstGate,
                    .unlockAfterArrival, .passFirstGate, .lockForDeparture, .countDeparture,
                    .checkForLastDeparture, .openSecondGate
                ), then: "b1", else:
                    If(process.isAt(anyOf: Action.Label.startBarrierRound) || state.secondGatePermits > 0, then: "b0", else: "b1"))
            }
            Refinement("BSpec", instance: abstract) { Map(\.locations, projecting: translatedPC) }
        }
    }
}

package enum BarriersChecks {
    package typealias Run = BarriersModel.Machine.ValidationScenario

    package static let twoProcesses = Run.run("TwoProcesses", configuration: .init(processCount: 2),
                                              checking: Set(BarriersModel.Machine.Property.allCases))
    package static let published = Run.run("published", configuration: .init(processCount: 6),
                                          checking: Set(BarriersModel.Machine.Property.allCases))
}
