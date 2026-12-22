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

    // Upstream's Spec has no fairness, so every step may wait forever.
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

    @TLAName("a0") @Unfair @Step private func startBarrierRound(_ id: Int) {}

    @TLAName("a1") @Unfair @Step private mutating func lockForArrival(_ id: Int) throws {
        try #when(lock == 1)
        lock = 0
    }

    @TLAName("a2") @Unfair @Step private mutating func countArrival(_ id: Int) { arrivalCount += 1 }

    @TLAName("a3") @Unfair @Step private func checkForLastArrival(_ id: Int) -> Bool { arrivalCount == processCount }

    @TLAName("a4") @Unfair @Step private mutating func openFirstGate(_ id: Int) { firstGatePermits += processCount }

    @TLAName("a5") @Unfair @Step private mutating func unlockAfterArrival(_ id: Int) { lock = 1 }

    @TLAName("a6") @Unfair @Step private mutating func passFirstGate(_ id: Int) throws {
        try #when(firstGatePermits > 0)
        firstGatePermits -= 1
    }

    @TLAName("a7") @Unfair @Step private mutating func lockForDeparture(_ id: Int) throws {
        try #when(lock == 1)
        lock = 0
    }

    @TLAName("a8") @Unfair @Step private mutating func countDeparture(_ id: Int) { arrivalCount -= 1 }

    @TLAName("a9") @Unfair @Step private func checkForLastDeparture(_ id: Int) -> Bool { arrivalCount == 0 }

    @TLAName("a10") @Unfair @Step private mutating func openSecondGate(_ id: Int) { secondGatePermits += processCount }

    @TLAName("a11") @Unfair @Step private mutating func unlockAfterDeparture(_ id: Int) { lock = 1 }

    @TLAName("a12") @Unfair @Step private mutating func passSecondGate(_ id: Int) throws {
        try #when(secondGatePermits > 0)
        secondGatePermits -= 1
    }

    func holdsLock(_ id: Int) -> Bool {
        position[id] == .countArrival || position[id] == .checkForLastArrival || position[id] == .openFirstGate
            || position[id] == .unlockAfterArrival || position[id] == .countDeparture
            || position[id] == .checkForLastDeparture || position[id] == .openSecondGate
            || position[id] == .unlockAfterDeparture
    }

    func isEnteringFirstChamber(_ id: Int) -> Bool {
        position[id] == .startBarrierRound || position[id] == .lockForArrival || position[id] == .countArrival
            || position[id] == .checkForLastArrival || position[id] == .openFirstGate
    }

    func isInFirstChamber(_ id: Int) -> Bool {
        isEnteringFirstChamber(id) || position[id] == .unlockAfterArrival || position[id] == .passFirstGate
    }

    func isEnteringSecondChamber(_ id: Int) -> Bool {
        position[id] == .lockForDeparture || position[id] == .countDeparture
            || position[id] == .checkForLastDeparture || position[id] == .openSecondGate
    }

    func isInSecondChamber(_ id: Int) -> Bool {
        isEnteringSecondChamber(id) || position[id] == .unlockAfterDeparture || position[id] == .passSecondGate
    }

    func hasArrived(_ id: Int) -> Bool {
        position[id] == .checkForLastArrival || position[id] == .openFirstGate || position[id] == .unlockAfterArrival
            || position[id] == .passFirstGate || position[id] == .lockForDeparture || position[id] == .countDeparture
    }

    func isBehindFirstGate(_ id: Int) -> Bool {
        position[id] == .unlockAfterArrival || position[id] == .passFirstGate
    }

    func isBehindSecondGate(_ id: Int) -> Bool {
        position[id] == .unlockAfterDeparture || position[id] == .passSecondGate
    }

    var lockHolders: Set<Int> { Set(processes.filter { id in holdsLock(id) }) }
    var firstChamber: Set<Int> { Set(processes.filter { id in isInFirstChamber(id) }) }
    var secondChamber: Set<Int> { Set(processes.filter { id in isInSecondChamber(id) }) }
    var enteringFirst: Bool { processes.contains { id in isEnteringFirstChamber(id) } }
    var enteringSecond: Bool { processes.contains { id in isEnteringSecondChamber(id) } }
    var arrivedProcesses: Set<Int> { Set(processes.filter { id in hasArrived(id) }) }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        (0...1).contains(lock) && firstGatePermits >= 0 && secondGatePermits >= 0
    }

    @TLAName("LockInv") @Invariant var lockInvariant: Bool {
        lockHolders.count <= 1 && (lockHolders.isEmpty || lock == 0)
    }

    @TLAName("Inv") @Invariant var invariant: Bool {
        (0...processCount).contains(firstGatePermits) && (0...processCount).contains(secondGatePermits)
            && arrivalCount == arrivedProcesses.count
            && (firstGatePermits <= 0 || processes.contains { id in isBehindFirstGate(id) })
            && (secondGatePermits <= 0 || processes.contains { id in isBehindSecondGate(id) })
            && (firstGatePermits == 0 || secondGatePermits == 0) && (!enteringFirst || !enteringSecond)
            && firstGatePermits <= firstChamber.count && (!enteringFirst || firstGatePermits == 0)
            && processes.allSatisfy { id in
                position[id] != .openFirstGate || (arrivalCount == processCount && processes.allSatisfy { other in
                    id == other || position[other] == .passFirstGate
                })
            }
            && secondGatePermits <= secondChamber.count && (!enteringSecond || secondGatePermits == 0)
            && processes.allSatisfy { id in
                position[id] != .openSecondGate || (arrivalCount == 0 && processes.allSatisfy { other in
                    id == other || position[other] == .passSecondGate
                })
            }
    }

    @TLAName("FlushInv") @Invariant var flushInvariant: Bool {
        (firstGatePermits <= 0 || firstGatePermits == firstChamber.count)
            && (secondGatePermits <= 0 || secondGatePermits == secondChamber.count)
    }

    /// Between a1 and a10 a process waits at Barrier's b1.
    func isWaitingAtBarrier(_ id: Int) -> Bool {
        isInFirstChamber(id) && position[id] != .startBarrierRound || isEnteringSecondChamber(id)
    }

    /// Barrier's position for each process: b1 while waiting, b0 at a0 or while the second gate is open.
    var barrierLocations: TotalMap<Int, String> {
        TotalMap(keys: processes) { id in
            isWaitingAtBarrier(id) ? "b1" : (position[id] == .startBarrierRound || secondGatePermits > 0 ? "b0" : "b1")
        }
    }

    @TLAName("BSpec") @Refinement var barrier: BarrierModel {
        BarrierModel(processCount: processCount, locations: SwiftTLA.formalProjection(barrierLocations))
    }
}
