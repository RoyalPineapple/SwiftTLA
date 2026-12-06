// Chandy–Misra dining philosophers, around a table of configurable size.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/DiningPhilosophers/DiningPhilosophers.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum DiningPhilosophersModel {
    package struct PhilosopherState: Hashable, Sendable {
        var hungry: Bool
    }

    package struct Fork: Hashable, Sendable {
        var holder: Int
        var clean: Bool
    }

    package enum Step: String, CaseIterable {
        case takeTurn = "Loop"
        case think = "Think"
        case eat = "Eat"
    }

    package static var spec: TLASpec {
        #spec("DiningPhilosophers") { model in
            Extends(.integers)
            let tableSize = model.parameter(tlaName: "NP", as: Int.self, in: Int.all)
            Assume(tableSize > 0)
            let seats = IntRange(1, through: tableSize)

            Algorithm("DiningPhilosophers") { scope in
                // Each fork starts dirty with its own seat, except fork 2 starts with seat 1.
                let forks = scope.sharedVar(initial: Dictionary<Int, Fork>.mapping(over: seats) { seat in
                    Fork.expression(holder: If(seat == 2, then: 1, else: seat), clean: false)
                })

                Each(seats, fairness: .weak) { seat, scope in
                    let philosopher = scope.localVar(initial: PhilosopherState(hungry: true))
                    let left = If(seat == 1, then: tableSize, else: seat - 1)
                    let right = If(seat == tableSize, then: 1, else: seat + 1)

                    Do(Step.takeTurn) {
                        let leftFork = forks[seat]
                        let rightFork = forks[right]
                        let canEatAtStart = leftFork.holder == seat && rightFork.holder == seat
                            && leftFork.clean && rightFork.clean

                        // Offer at most one dirty fork per turn, with the left fork taking priority.
                        If(leftFork.holder == seat && !leftFork.clean) {
                            forks[seat].set(Fork.expression(holder: left, clean: true))
                        }.ElseIf(rightFork.holder == seat && !rightFork.clean) {
                            forks[right].set(Fork.expression(holder: right, clean: true))
                        }

                        If(!philosopher.hungry) {
                            Goto(Step.think)
                        }.ElseIf(canEatAtStart) { Goto(Step.eat) } else: { Goto(Step.takeTurn) }
                    }

                    Do(Step.think) {
                        philosopher.hungry.set(true)
                        Goto(Step.takeTurn)
                    }

                    Do(Step.eat) {
                        philosopher.hungry.set(false)
                        forks[seat].clean.set(false)
                        forks[right].clean.set(false)
                        Goto(Step.takeTurn)
                    }

                    Invariant("TypeOK") {
                        forks.keys == seats && seats.contains(forks[seat].holder)
                            && Bool.all.contains(forks[seat].clean) && Bool.all.contains(philosopher.hungry)
                            && seat.isAt(anyOf: Step.takeTurn, .think, .eat)
                    }
                    Invariant("ExclusiveAccess") {
                        seat == right || !(At(Step.eat, seat) && At(Step.eat, right))
                    }
                    AlwaysEventually("NobodyStarves", !philosopher.hungry)
                }
            }
        }
    }
}

package enum DiningPhilosophersChecks {
    package typealias Run = DiningPhilosophersModel.Machine.ValidationScenario

    package static func fair(_ name: String, seats: Int) throws -> Run {
        try .run(name, configuration: .init(tableSize: seats), checking: [.TypeOK, .ExclusiveAccess, .NobodyStarves])
    }

    package static var fiveSeats: Run { get throws { try fair("NP5", seats: 5) } }

    package static var safety: Run {
        get throws {
            try .run("apNP5", label: "AP NP5", configuration: .init(tableSize: 5),
                     checking: [.TypeOK, .ExclusiveAccess], behavior: .initialAndNext)
        }
    }

    // Both fork references coincide at a table for one.
    package static var oneSeat: Run { get throws { try fair("OneSeat", seats: 1) } }
    package static var sixSeats: Run { get throws { try fair("SixSeats", seats: 6) } }
}
