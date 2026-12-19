// Two gates and a shared counter implement a reusable barrier for a group of processes.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/barriers/Barriers.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("Barriers") @TLAModel
package struct BarriersModel {
    package enum Location: String, CaseIterable {
        case startBarrierRound = "a0"
        case lockForArrival = "a1"
        case countArrival = "a2"
        case checkForLastArrival = "a3"
        case openFirstGate = "a4"
        case unlockAfterArrival = "a5"
        case passFirstGate = "a6"
        case lockForDeparture = "a7"
        case countDeparture = "a8"
        case checkForLastDeparture = "a9"
        case openSecondGate = "a10"
        case unlockAfterDeparture = "a11"
        case passSecondGate = "a12"
    }

    @TLAName("N") package let processCount: Int

    @TLAName("gate_2") private(set) package var secondGatePermits = 0
    private(set) package var lock = 1
    @TLAName("gate_1") private(set) package var firstGatePermits = 0
    @TLAName("rdv") private(set) package var arrivalCount = 0
    @TLAName("pc") private(set) package var locations: [Int: Location]

    var processes: ClosedRange<Int> { 1...processCount }

    init(processCount: Int) {
        self.processCount = processCount
        locations = Dictionary(uniqueKeysWithValues: (1...processCount).map { process in (process, Location.startBarrierRound) })
    }

    @Assumption var validPopulation: Bool { processCount > 0 }

    @TLAName("a0") @Action mutating func startBarrierRound(@In(\Self.processes) process: Int) throws {
        try #when(locations[process]! == .startBarrierRound)
        locations[process] = .lockForArrival
    }

    @TLAName("a1") @Action mutating func lockForArrival(@In(\Self.processes) process: Int) throws {
        try #when(locations[process]! == .lockForArrival)
        try #when(lock == 1)
        lock = 0
        locations[process] = .countArrival
    }

    @TLAName("a2") @Action mutating func countArrival(@In(\Self.processes) process: Int) throws {
        try #when(locations[process]! == .countArrival)
        arrivalCount += 1
        locations[process] = .checkForLastArrival
    }

    @TLAName("a3") @Action mutating func checkForLastArrival(@In(\Self.processes) process: Int) throws {
        try #when(locations[process]! == .checkForLastArrival)
        locations[process] = arrivalCount == processCount ? Location.openFirstGate : Location.unlockAfterArrival
    }

    @TLAName("a4") @Action mutating func openFirstGate(@In(\Self.processes) process: Int) throws {
        try #when(locations[process]! == .openFirstGate)
        firstGatePermits += processCount
        locations[process] = .unlockAfterArrival
    }

    @TLAName("a5") @Action mutating func unlockAfterArrival(@In(\Self.processes) process: Int) throws {
        try #when(locations[process]! == .unlockAfterArrival)
        lock = 1
        locations[process] = .passFirstGate
    }

    @TLAName("a6") @Action mutating func passFirstGate(@In(\Self.processes) process: Int) throws {
        try #when(locations[process]! == .passFirstGate)
        try #when(firstGatePermits > 0)
        firstGatePermits -= 1
        locations[process] = .lockForDeparture
    }

    @TLAName("a7") @Action mutating func lockForDeparture(@In(\Self.processes) process: Int) throws {
        try #when(locations[process]! == .lockForDeparture)
        try #when(lock == 1)
        lock = 0
        locations[process] = .countDeparture
    }

    @TLAName("a8") @Action mutating func countDeparture(@In(\Self.processes) process: Int) throws {
        try #when(locations[process]! == .countDeparture)
        arrivalCount -= 1
        locations[process] = .checkForLastDeparture
    }

    @TLAName("a9") @Action mutating func checkForLastDeparture(@In(\Self.processes) process: Int) throws {
        try #when(locations[process]! == .checkForLastDeparture)
        locations[process] = arrivalCount == 0 ? Location.openSecondGate : Location.unlockAfterDeparture
    }

    @TLAName("a10") @Action mutating func openSecondGate(@In(\Self.processes) process: Int) throws {
        try #when(locations[process]! == .openSecondGate)
        secondGatePermits += processCount
        locations[process] = .unlockAfterDeparture
    }

    @TLAName("a11") @Action mutating func unlockAfterDeparture(@In(\Self.processes) process: Int) throws {
        try #when(locations[process]! == .unlockAfterDeparture)
        lock = 1
        locations[process] = .passSecondGate
    }

    @TLAName("a12") @Action mutating func passSecondGate(@In(\Self.processes) process: Int) throws {
        try #when(locations[process]! == .passSecondGate)
        try #when(secondGatePermits > 0)
        secondGatePermits -= 1
        locations[process] = .startBarrierRound
    }

    static let lockStations = Set([Location.countArrival, .checkForLastArrival, .openFirstGate, .unlockAfterArrival,
        .countDeparture, .checkForLastDeparture, .openSecondGate, .unlockAfterDeparture])
    static let firstChamberStations = Set([Location.startBarrierRound, .lockForArrival, .countArrival, .checkForLastArrival,
        .openFirstGate, .unlockAfterArrival, .passFirstGate])
    static let secondChamberStations = Set([Location.lockForDeparture, .countDeparture, .checkForLastDeparture, .openSecondGate,
        .unlockAfterDeparture, .passSecondGate])
    static let firstEntrance = Set([Location.startBarrierRound, .lockForArrival, .countArrival, .checkForLastArrival,
        .openFirstGate])
    static let secondEntrance = Set([Location.lockForDeparture, .countDeparture, .checkForLastDeparture, .openSecondGate])
    static let arrivedStations = Set([Location.checkForLastArrival, .openFirstGate, .unlockAfterArrival, .passFirstGate,
        .lockForDeparture, .countDeparture])
    static let firstGateStations = Set([Location.unlockAfterArrival, .passFirstGate])
    static let secondGateStations = Set([Location.unlockAfterDeparture, .passSecondGate])
    static let refinementWaitingStations = Set([Location.lockForArrival, .countArrival, .checkForLastArrival, .openFirstGate,
        .unlockAfterArrival, .passFirstGate, .lockForDeparture, .countDeparture, .checkForLastDeparture, .openSecondGate])

    var lockHolders: Set<Int> { Set(processes.filter { process in Self.lockStations.contains(locations[process]!) }) }
    var firstChamber: Set<Int> { Set(processes.filter { process in Self.firstChamberStations.contains(locations[process]!) }) }
    var secondChamber: Set<Int> { Set(processes.filter { process in Self.secondChamberStations.contains(locations[process]!) }) }
    var enteringFirst: Bool { processes.contains { process in Self.firstEntrance.contains(locations[process]!) } }
    var enteringSecond: Bool { processes.contains { process in Self.secondEntrance.contains(locations[process]!) } }
    var arrivedProcesses: Set<Int> { Set(processes.filter { process in Self.arrivedStations.contains(locations[process]!) }) }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        (0...1).contains(lock) && firstGatePermits >= 0 && secondGatePermits >= 0
            && Set(locations.keys) == Set(processes) && processes.allSatisfy { process in Location.allCases.contains(locations[process]!) }
    }

    @TLAName("LockInv") @Invariant var lockInvariant: Bool {
        lockHolders.count <= 1 && (lockHolders.isEmpty || lock == 0)
    }

    @TLAName("Inv") @Invariant var invariant: Bool {
        (0...processCount).contains(firstGatePermits) && (0...processCount).contains(secondGatePermits)
            && arrivalCount == arrivedProcesses.count
            && (firstGatePermits <= 0 || processes.contains { process in Self.firstGateStations.contains(locations[process]!) })
            && (secondGatePermits <= 0 || processes.contains { process in Self.secondGateStations.contains(locations[process]!) })
            && (firstGatePermits == 0 || secondGatePermits == 0) && (!enteringFirst || !enteringSecond)
            && firstGatePermits <= firstChamber.count && (!enteringFirst || firstGatePermits == 0)
            && processes.allSatisfy { process in
                locations[process]! != .openFirstGate || (arrivalCount == processCount && processes.allSatisfy { other in
                    process == other || locations[other]! == .passFirstGate
                })
            }
            && secondGatePermits <= secondChamber.count && (!enteringSecond || secondGatePermits == 0)
            && processes.allSatisfy { process in
                locations[process]! != .openSecondGate || (arrivalCount == 0 && processes.allSatisfy { other in
                    process == other || locations[other]! == .passSecondGate
                })
            }
    }

    @TLAName("FlushInv") @Invariant var flushInvariant: Bool {
        (firstGatePermits <= 0 || firstGatePermits == firstChamber.count)
            && (secondGatePermits <= 0 || secondGatePermits == secondChamber.count)
    }

    var translatedLocations: [Int: String] {
        Dictionary(uniqueKeysWithValues: processes.map { process in
            (process, Self.refinementWaitingStations.contains(locations[process]!) ? "b1"
                : (locations[process]! == .startBarrierRound || secondGatePermits > 0 ? "b0" : "b1"))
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
