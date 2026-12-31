// Chandy–Misra dining philosophers, around a table of configurable size.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/DiningPhilosophers/DiningPhilosophersPCal.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("DiningPhilosophersPCal") @TLAModel
package struct DiningPhilosophersModel {
    package struct PhilosopherState: Hashable, Sendable {
        var hungry: Bool
    }

    package struct Fork: Hashable, Sendable {
        var holder: Int
        var clean: Bool
    }

    @TLAName("NP") package let tableSize: Int
    private(set) package var forks: TotalMap<Int, Fork>
    private(set) package var philosopher: TotalMap<Int, PhilosopherState>

    var seats: ClosedRange<Int> { 1...tableSize }

    init(tableSize: Int) {
        self.tableSize = tableSize
        forks = TotalMap(keys: 1...tableSize) { seat in Fork(holder: seat == 2 ? 1 : seat, clean: false) }
        philosopher = TotalMap(keys: 1...tableSize, repeating: PhilosopherState(hungry: true))
    }

    @Assumption var validTableSize: Bool { tableSize > 0 }

    @TLAName("DiningPhilosophers") @Process
    private static func philosopherAtSeat(@In(\Self.seats) process: Int) async throws {
        while true {
            if let thinking = try await takeTurn(process) {
                if thinking {
                    try await think(process)
                } else {
                    try await eat(process)
                }
            }
        }
    }

    @TLAName("Loop")
    @Step private mutating func takeTurn(_ process: Int) -> Bool? {
        let left = process == 1 ? tableSize : process - 1
        let right = process == tableSize ? 1 : process + 1
        let leftFork = forks[process]
        let rightFork = forks[right]
        let canEatAtStart = leftFork.holder == process && rightFork.holder == process && leftFork.clean && rightFork.clean

        // The left dirty fork takes priority when both could be offered.
        if leftFork.holder == process && !leftFork.clean {
            forks[process] = Fork(holder: left, clean: true)
        } else if rightFork.holder == process && !rightFork.clean {
            forks[right] = Fork(holder: right, clean: true)
        }

        if !philosopher[process].hungry {
            return true
        } else if canEatAtStart {
            return false
        } else {
            // Loop completes even when no fork moved. The next turn is another Loop.
            return nil
        }
    }

    @TLAName("Think")
    @Step private mutating func think(_ process: Int) {
        philosopher[process] = PhilosopherState(hungry: true)
    }

    @TLAName("Eat")
    @Step private mutating func eat(_ process: Int) {
        let right = process == tableSize ? 1 : process + 1
        philosopher[process] = PhilosopherState(hungry: false)
        forks = TotalMap(keys: seats) { seat in
            seat == process || seat == right ? Fork(holder: forks[seat].holder, clean: false) : forks[seat]
        }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(forks.keys) == Set(seats) && seats.allSatisfy { seat in seats.contains(forks[seat].holder) }
            && Set(philosopher.keys) == Set(seats)
            && seats.allSatisfy { seat in
                position[seat] == .takeTurn || position[seat] == .think || position[seat] == .eat
            }
    }

    @TLAName("ExclusiveAccess") @Invariant var exclusiveAccess: Bool {
        seats.allSatisfy { seat in
            let right = seat == tableSize ? 1 : seat + 1
            return seat == right || !(position[seat] == .eat && position[right] == .eat)
        }
    }

    @TLAName("NobodyStarves") @Temporal func nobodyStarves(@In(\Self.seats) seat: Int) -> TemporalProperty {
        .alwaysEventually(!philosopher[seat].hungry)
    }
}
