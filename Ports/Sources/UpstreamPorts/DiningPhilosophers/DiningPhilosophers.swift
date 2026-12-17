// Chandy–Misra dining philosophers, around a table of configurable size.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/DiningPhilosophers/DiningPhilosophersPCal.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "DiningPhilosophersPCal")
package struct DiningPhilosophersModel {
    package struct PhilosopherState: Hashable, Sendable {
        var hungry: Bool
    }

    package struct Fork: Hashable, Sendable {
        var holder: Int
        var clean: Bool
    }

    @TLAName("NP") package let tableSize: Int
    package var forks: [Int: Fork]
    package var philosopher: [Int: PhilosopherState]

    var seats: ClosedRange<Int> { 1...tableSize }

    init(tableSize: Int) {
        self.tableSize = tableSize
        forks = Dictionary(uniqueKeysWithValues: (1...tableSize).map { seat in
            (seat, Fork(holder: seat == 2 ? 1 : seat, clean: false))
        })
        philosopher = Dictionary(uniqueKeysWithValues: (1...tableSize).map { seat in
            (seat, PhilosopherState(hungry: true))
        })
    }

    @Assumption var validTableSize: Bool { tableSize > 0 }

    @Process("DiningPhilosophers")
    static func philosopherAtSeat(@In(\Self.seats) process: Int) async throws {
        while true {
            if try await takeTurn(process) {
                try await think(process)
            } else {
                try await eat(process)
            }
        }
    }

    @TLAName("Loop")
    mutating func takeTurn(_ process: Int) -> Progress<Bool> {
        let left = process == 1 ? tableSize : process - 1
        let right = process == tableSize ? 1 : process + 1
        let leftFork = forks[process]!
        let rightFork = forks[right]!
        let canEatAtStart = leftFork.holder == process && rightFork.holder == process && leftFork.clean && rightFork.clean

        // The left dirty fork takes priority when both could be offered.
        if leftFork.holder == process && !leftFork.clean {
            forks[process] = Fork(holder: left, clean: true)
        } else if rightFork.holder == process && !rightFork.clean {
            forks[right] = Fork(holder: right, clean: true)
        }

        if !philosopher[process]!.hungry {
            return .completed(true)
        } else if canEatAtStart {
            return .completed(false)
        } else {
            return .pending
        }
    }

    @TLAName("Think")
    mutating func think(_ process: Int) {
        philosopher[process] = PhilosopherState(hungry: true)
    }

    @TLAName("Eat")
    mutating func eat(_ process: Int) {
        let right = process == tableSize ? 1 : process + 1
        philosopher[process] = PhilosopherState(hungry: false)
        forks = Dictionary(uniqueKeysWithValues: seats.map { seat in
            (seat, seat == process || seat == right ? Fork(holder: forks[seat]!.holder, clean: false) : forks[seat]!)
        })
    }

    @Fairness var progress: FairnessRule<Action> {
        .weakForEachProcess(excluding: [])
    }

    @Invariant("TypeOK") var typeOK: Bool {
        Set(forks.keys) == Set(seats) && seats.allSatisfy { seat in seats.contains(forks[seat]!.holder) }
            && Set(philosopher.keys) == Set(seats)
            && seats.allSatisfy { seat in
                position(of: seat) == .takeTurn || position(of: seat) == .think || position(of: seat) == .eat
            }
    }

    @Invariant("ExclusiveAccess") var exclusiveAccess: Bool {
        seats.allSatisfy { seat in
            let right = seat == tableSize ? 1 : seat + 1
            return seat == right || !(position(of: seat) == .eat && position(of: right) == .eat)
        }
    }

    @Temporal("NobodyStarves") func nobodyStarves(@In(\Self.seats) seat: Int) -> TemporalProperty {
        .alwaysEventually(!philosopher[seat]!.hungry)
    }
}

package enum DiningPhilosophersChecks {
    package typealias Run = DiningPhilosophersModel.Machine.ValidationScenario

    private static func fair(_ name: String, seats: Int) -> Run {
        .run(name, configuration: .init(tableSize: seats), checking: [.TypeOK, .ExclusiveAccess, .NobodyStarves])
    }

    package static let fiveSeats: Run = fair("NP5", seats: 5)

    package static let safety: Run = .run("apNP5", label: "AP NP5", configuration: .init(tableSize: 5),
                    checking: [.TypeOK, .ExclusiveAccess], behavior: .initialAndNext)

    // Both fork references coincide at a table for one.
    package static let oneSeat: Run = fair("OneSeat", seats: 1)
    package static let sixSeats: Run = fair("SixSeats", seats: 6)

    // Must-fail check for NobodyStarves ([]<>(~hungry[p])), where the philosopher.hungry local replaces hungry[p].
    // INIT/NEXT drops fairness, so a behavior may stutter at Init, where every philosopher is hungry.
    package static let unfairTwoSeats: Run = .run("UnfairTwoSeats", configuration: .init(tableSize: 2),
                    checking: [.TypeOK, .ExclusiveAccess], expectingViolations: [.NobodyStarves],
                    deadlock: nil, behavior: .initialAndNext)
}
