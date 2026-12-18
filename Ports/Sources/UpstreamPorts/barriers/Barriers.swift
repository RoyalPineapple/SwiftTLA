// Two gates and a shared counter implement a reusable barrier for a group of processes.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/barriers/Barriers.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("Barriers") @TLAModel
package struct BarriersModel {
    @TLAName("N") package let processCount: Int

    @TLAName("gate_2") private(set) package var secondGatePermits = 0
    private(set) package var lock = 1
    @TLAName("gate_1") private(set) package var firstGatePermits = 0
    @TLAName("rdv") private(set) package var arrivalCount = 0

    var processes: ClosedRange<Int> { 1...processCount }

    init(processCount: Int) {
        self.processCount = processCount
    }

    @Assumption var validPopulation: Bool { processCount > 0 }

    @TLAName("proc") @Process
    private static func proc(@In(\Self.processes) id: Int) async throws {
        while true {
            try await startBarrierRound(id)
            try await lockForArrival(id)
            try await countArrival(id)
            if try await checkForLastArrival(id) {
                try await openFirstGate(id)
            }
            try await unlockAfterArrival(id)
            try await passFirstGate(id)
            try await lockForDeparture(id)
            try await countDeparture(id)
            if try await checkForLastDeparture(id) {
                try await openSecondGate(id)
            }
            try await unlockAfterDeparture(id)
            try await passSecondGate(id)
        }
    }

    @TLAName("a0") @Step private func startBarrierRound(_ id: Int) {}

    @TLAName("a1") @Step private mutating func lockForArrival(_ id: Int) throws {
        try #when(lock == 1)
        lock = 0
    }

    @TLAName("a2") @Step private mutating func countArrival(_ id: Int) {
        arrivalCount += 1
    }

    /// Whether every process has arrived, so this one opens the first gate.
    @TLAName("a3") @Step private func checkForLastArrival(_ id: Int) -> Bool {
        arrivalCount == processCount
    }

    @TLAName("a4") @Step private mutating func openFirstGate(_ id: Int) {
        firstGatePermits += processCount
    }

    @TLAName("a5") @Step private mutating func unlockAfterArrival(_ id: Int) {
        lock = 1
    }

    @TLAName("a6") @Step private mutating func passFirstGate(_ id: Int) throws {
        try #when(firstGatePermits > 0)
        firstGatePermits -= 1
    }

    @TLAName("a7") @Step private mutating func lockForDeparture(_ id: Int) throws {
        try #when(lock == 1)
        lock = 0
    }

    @TLAName("a8") @Step private mutating func countDeparture(_ id: Int) {
        arrivalCount -= 1
    }

    /// Whether every process has left the first chamber, so this one opens the second gate.
    @TLAName("a9") @Step private func checkForLastDeparture(_ id: Int) -> Bool {
        arrivalCount == 0
    }

    @TLAName("a10") @Step private mutating func openSecondGate(_ id: Int) {
        secondGatePermits += processCount
    }

    @TLAName("a11") @Step private mutating func unlockAfterDeparture(_ id: Int) {
        lock = 1
    }

    @TLAName("a12") @Step private mutating func passSecondGate(_ id: Int) throws {
        try #when(secondGatePermits > 0)
        secondGatePermits -= 1
    }

    var lockHolders: Set<Int> {
        Set(processes.filter { process in
            position[process] == .countArrival || position[process] == .checkForLastArrival
                || position[process] == .openFirstGate || position[process] == .unlockAfterArrival
                || position[process] == .countDeparture || position[process] == .checkForLastDeparture
                || position[process] == .openSecondGate || position[process] == .unlockAfterDeparture
        })
    }
    var firstChamber: Set<Int> {
        Set(processes.filter { process in
            position[process] == .startBarrierRound || position[process] == .lockForArrival
                || position[process] == .countArrival || position[process] == .checkForLastArrival
                || position[process] == .openFirstGate || position[process] == .unlockAfterArrival
                || position[process] == .passFirstGate
        })
    }
    var secondChamber: Set<Int> {
        Set(processes.filter { process in
            position[process] == .lockForDeparture || position[process] == .countDeparture
                || position[process] == .checkForLastDeparture || position[process] == .openSecondGate
                || position[process] == .unlockAfterDeparture || position[process] == .passSecondGate
        })
    }
    var enteringFirst: Bool {
        processes.contains { process in
            position[process] == .startBarrierRound || position[process] == .lockForArrival
                || position[process] == .countArrival || position[process] == .checkForLastArrival
                || position[process] == .openFirstGate
        }
    }
    var enteringSecond: Bool {
        processes.contains { process in
            position[process] == .lockForDeparture || position[process] == .countDeparture
                || position[process] == .checkForLastDeparture || position[process] == .openSecondGate
        }
    }
    var arrivedProcesses: Set<Int> {
        Set(processes.filter { process in
            position[process] == .checkForLastArrival || position[process] == .openFirstGate
                || position[process] == .unlockAfterArrival || position[process] == .passFirstGate
                || position[process] == .lockForDeparture || position[process] == .countDeparture
        })
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        (0...1).contains(lock) && firstGatePermits >= 0 && secondGatePermits >= 0
    }

    @TLAName("LockInv") @Invariant var lockInvariant: Bool {
        lockHolders.count <= 1 && (lockHolders.isEmpty || lock == 0)
    }

    @TLAName("Inv") @Invariant var invariant: Bool {
        (0...processCount).contains(firstGatePermits) && (0...processCount).contains(secondGatePermits)
            && arrivalCount == arrivedProcesses.count
            && (firstGatePermits <= 0 || processes.contains { process in
                position[process] == .unlockAfterArrival || position[process] == .passFirstGate
            })
            && (secondGatePermits <= 0 || processes.contains { process in
                position[process] == .unlockAfterDeparture || position[process] == .passSecondGate
            })
            && (firstGatePermits == 0 || secondGatePermits == 0) && (!enteringFirst || !enteringSecond)
            && firstGatePermits <= firstChamber.count && (!enteringFirst || firstGatePermits == 0)
            && processes.allSatisfy { process in
                position[process] != .openFirstGate || (arrivalCount == processCount && processes.allSatisfy { other in
                    process == other || position[other] == .passFirstGate
                })
            }
            && secondGatePermits <= secondChamber.count && (!enteringSecond || secondGatePermits == 0)
            && processes.allSatisfy { process in
                position[process] != .openSecondGate || (arrivalCount == 0 && processes.allSatisfy { other in
                    process == other || position[other] == .passSecondGate
                })
            }
    }

    @TLAName("FlushInv") @Invariant var flushInvariant: Bool {
        (firstGatePermits <= 0 || firstGatePermits == firstChamber.count)
            && (secondGatePermits <= 0 || secondGatePermits == secondChamber.count)
    }

    /// Barrier's `pc`: `b1` from `a1` through `a10`, `b0` at `a0`, and at `a11` or `a12` `b0` once the second gate is open.
    var translatedLocations: [Int: String] {
        Dictionary(uniqueKeysWithValues: processes.map { process in
            let waiting = position[process] == .lockForArrival || position[process] == .countArrival
                || position[process] == .checkForLastArrival || position[process] == .openFirstGate
                || position[process] == .unlockAfterArrival || position[process] == .passFirstGate
                || position[process] == .lockForDeparture || position[process] == .countDeparture
                || position[process] == .checkForLastDeparture || position[process] == .openSecondGate
            return (process, waiting ? "b1" : (position[process] == .startBarrierRound || secondGatePermits > 0 ? "b0" : "b1"))
        })
    }

    @TLAName("BSpec") @Refinement var barrier: (configuration: BarrierModel.Configuration, state: BarrierModel.State) {
        (configuration: .init(processCount: processCount), state: .init(locations: SwiftTLA.formalProjection(translatedLocations)))
    }
}

package enum BarriersChecks {
    package typealias Run = BarriersModel.Machine.ValidationScenario

    package static let twoProcesses = Run.run("TwoProcesses", configuration: .init(processCount: 2),
                                              checking: Set(BarriersModel.Machine.Property.allCases))
    package static let published = Run.run("published", configuration: .init(processCount: 6),
                                          checking: Set(BarriersModel.Machine.Property.allCases))
}
