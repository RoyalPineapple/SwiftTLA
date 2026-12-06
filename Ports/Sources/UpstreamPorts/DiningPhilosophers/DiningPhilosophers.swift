// Chandy–Misra dining philosophers, with five seats around the table.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/DiningPhilosophers/DiningPhilosophers.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct DiningPhilosophersModel: Sendable {
    package struct PhilosopherState: Hashable, Sendable {
        var hungry: Bool
    }

    package struct Fork: Hashable, Sendable {
        var holder: Int
        var clean: Bool
    }

    package enum Step: String, CaseIterable {
        case offerFork = "Loop"
        case think = "Think"
        case eat = "Eat"
    }

    package static var spec: TLASpec {
        #spec("DiningPhilosophers") {
            Extends(.integers)
            let seats = IntRange(1, through: 5)

            Algorithm("DiningPhilosophers") { scope in
                // Seat 1 starts with both adjacent forks. Every fork starts dirty.
                let forks = scope.sharedVar(initial: Dictionary<Int, Fork>.mapping(over: seats) { seat in
                    Fork.expression(holder: If(seat == 2, then: 1, else: seat), clean: false)
                })

                let ExclusiveAccess = Invariant {
                    seats.allSatisfy { seat in
                        !(At(Step.eat, seat) && At(Step.eat, If(seat == 5, then: 1, else: seat + 1)))
                    }
                }

                Each(seats, fairness: .weak) { seat, scope in
                    let philosopher = scope.localVar(initial: PhilosopherState(hungry: true))
                    let left = If(seat == 1, then: 5, else: seat - 1)
                    let right = If(seat == 5, then: 1, else: seat + 1)

                    Do(Step.offerFork) {
                        let leftFork = forks[seat]
                        let rightFork = forks[right]
                        let canEat = leftFork.holder == seat && rightFork.holder == seat
                            && leftFork.clean && rightFork.clean

                        // Offer at most one dirty fork per turn, with the left fork taking priority.
                        If(leftFork.holder == seat && !leftFork.clean) {
                            forks[seat].set(Fork.expression(holder: left, clean: true))
                        } else: {
                            If(rightFork.holder == seat && !rightFork.clean) {
                                forks[right].set(Fork.expression(holder: right, clean: true))
                            }
                        }

                        If(!philosopher.hungry) {
                            Goto(Step.think)
                        } else: {
                            If(canEat) { Goto(Step.eat) } else: { Goto(Step.offerFork) }
                        }
                    }

                    Do(Step.think) {
                        philosopher.hungry.set(true)
                        Goto(Step.offerFork)
                    }

                    Do(Step.eat) {
                        philosopher.hungry.set(false)
                        forks[seat].clean.set(false)
                        forks[right].clean.set(false)
                        Goto(Step.offerFork)
                    }

                    let TypeOK = Invariant {
                        forks.keys == seats && seats.contains(forks[seat].holder)
                            && Bool.all.contains(forks[seat].clean) && Bool.all.contains(philosopher.hungry)
                            && seat.isAt(anyOf: Step.offerFork, .think, .eat)
                    }
                    AlwaysEventually("NobodyStarves", !philosopher.hungry)

                    Validation("NP5") {}
                    Validation("apNP5", label: "AP NP5") {}
                        .checking(only: [TypeOK, ExclusiveAccess])
                        .behavior(.initialAndNext)
                }
            }
        }
    }
}
