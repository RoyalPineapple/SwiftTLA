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

    package struct Configuration: Sendable {
        @TLAName("NP") package let tableSize: Int
    }

    package struct State {
        package var forks: [Int: Fork]
    }

    package enum Action: Hashable, Sendable {
        @TLAName("Loop") case takeTurn(process: Int)
        @TLAName("Think") case think(process: Int)
        @TLAName("Eat") case eat(process: Int)
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "DiningPhilosophers") { (model: SpecificationScope, config: Configuration.Fields) in
            Extends(.integers)
            Assume(config.tableSize > 0)
            let seats = IntRange(1, through: config.tableSize)
            // Each fork starts dirty with its own seat, except fork 2 starts with seat 1.
            let state = State.initially(in: model, forks: .value(Dictionary<Int, Fork>.mapping(over: seats) { seat in
                Fork.expression(holder: If(seat == 2, then: 1, else: seat), clean: false)
            }))

            Algorithm("DiningPhilosophers") {
                Each(seats, fairness: .weak) { seat, scope in
                    let philosopher = scope.localVar(initial: PhilosopherState(hungry: true))
                    let left = If(seat == 1, then: config.tableSize, else: seat - 1)
                    let right = If(seat == config.tableSize, then: 1, else: seat + 1)

                    Do(Action.Label.takeTurn) {
                        let leftFork = state.forks[seat]
                        let rightFork = state.forks[right]
                        let canEatAtStart = leftFork.holder == seat && rightFork.holder == seat
                            && leftFork.clean && rightFork.clean

                        // Offer at most one dirty fork per turn, with the left fork taking priority.
                        If(leftFork.holder == seat && !leftFork.clean) {
                            state.forks[seat].set(Fork.expression(holder: left, clean: true))
                        }.ElseIf(rightFork.holder == seat && !rightFork.clean) {
                            state.forks[right].set(Fork.expression(holder: right, clean: true))
                        }

                        If(!philosopher.hungry) {
                            Goto(Action.Label.think)
                        }.ElseIf(canEatAtStart) { Goto(Action.Label.eat) } else: { Goto(Action.Label.takeTurn) }
                    }

                    Do(Action.Label.think) {
                        philosopher.hungry.set(true)
                        Goto(Action.Label.takeTurn)
                    }

                    Do(Action.Label.eat) {
                        philosopher.hungry.set(false)
                        // A step assigns `forks` once, as a PlusCal label does. Neither write changes a holder.
                        state.forks.set(state.forks
                            .updating(seat, to: Fork.expression(holder: state.forks[seat].holder, clean: false))
                            .updating(right, to: Fork.expression(holder: state.forks[right].holder, clean: false)))
                        Goto(Action.Label.takeTurn)
                    }

                    Invariant("TypeOK") {
                        state.forks.keys == seats && seats.contains(state.forks[seat].holder)
                            && Bool.all.contains(state.forks[seat].clean) && Bool.all.contains(philosopher.hungry)
                            && seat.isAt(anyOf: Action.Label.takeTurn, .think, .eat)
                    }
                    Invariant("ExclusiveAccess") {
                        seat == right || !(At(Action.Label.eat, seat) && At(Action.Label.eat, right))
                    }
                    AlwaysEventually("NobodyStarves", !philosopher.hungry)
                }
            }
        }
    }
}

package enum DiningPhilosophersChecks {
    package typealias Run = DiningPhilosophersModel.Machine.ValidationScenario

    package static func fair(_ name: String, seats: Int) -> Run {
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
