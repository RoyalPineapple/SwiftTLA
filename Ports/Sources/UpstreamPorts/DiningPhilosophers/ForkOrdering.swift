// Odd seats take the left fork first and even seats take the right. Each philosopher has one strong fairness obligation.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/DiningPhilosophers/DiningPhilosophers.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum ForkOrdering {
    package struct Configuration {
        @TLAName("N") package let seatCount: Int
    }

    package struct State {
        @TLAName("philosophers") package var held: [Int: Set<Int>]
        @TLAName("forks") package var available: Set<Int>
    }

    package enum Action: Hashable, Sendable {
        @TLAName("TakeLeft") case takeLeft(seat: Int)
        @TLAName("TakeRight") case takeRight(seat: Int)
        @TLAName("Release") case release(seat: Int)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "DiningPhilosophers") {
            (scope: SpecificationScope, config: Configuration.Fields) in
            let seats = IntRange(1, through: config.seatCount)
            Assume(config.seatCount > 0)
            Assume(seats.allSatisfy { seat in
                let right = seat.modulo(config.seatCount) + 1
                return seats.contains(right) && right != seat
            })
            Assume(seats.mapping { seat in seat.modulo(config.seatCount) + 1 } == seats)
            let state = State.initially(in: scope,
                held: .value(Dictionary<Int, Set<Int>>.mapping(over: seats) { _ in Set<Int>() }),
                available: .value(seats))

            // A seat's number is also the number of its left fork.
            let takeLeft = Do(Action.Label.takeLeft, over: seats) { seat in
                let right = seat.modulo(config.seatCount) + 1
                Guard(seat.modulo(2) != 0 || state.held[seat] == Set<Int>().inserting(right))
                Guard(state.available.contains(seat))
                state.available.remove(seat)
                state.held[seat].set(state.held[seat].inserting(seat))
            }
            let takeRight = Do(Action.Label.takeRight, over: seats) { seat in
                let right = seat.modulo(config.seatCount) + 1
                Guard(seat.modulo(2) != 1 || state.held[seat] == Set<Int>().inserting(seat))
                Guard(state.available.contains(right))
                state.available.remove(right)
                state.held[seat].set(state.held[seat].inserting(right))
            }
            let release = Do(Action.Label.release, over: seats) { seat in
                let right = seat.modulo(config.seatCount) + 1
                let both = Set<Int>().inserting(seat).inserting(right)
                Guard(state.held[seat] == both)
                state.available.set(state.available.union(both))
                state.held[seat].set(Set<Int>())
            }
            StrongFairness(eachOf: [takeLeft, takeRight, release])

            Invariant("TypeOK") {
                state.held.keys == seats && seats.allSatisfy { seat in state.held[seat].isSubset(of: seats) }
                state.available.isSubset(of: seats)
            }
            Invariant("NoDeadlock") {
                seats.contains { seat in
                    takeLeft.isEnabled(for: seat) || takeRight.isEnabled(for: seat) || release.isEnabled(for: seat)
                }
            }
            AlwaysEventually("NoLivelock", seats.contains { seat in state.held[seat].count == 2 })
            Temporal("NoStarvation", forEach: seats) { seat in .alwaysEventually(state.held[seat].count == 2) }
        }
    }
}

package enum ForkOrderingChecks {
    package typealias Run = ForkOrdering.Machine.ValidationScenario

    package static let standard = Run.run("Standard", configuration: .init(seatCount: 5),
        checking: [.TypeOK, .NoDeadlock, .NoLivelock, .NoStarvation])
    package static let animation = Run.run("Animation", configuration: .init(seatCount: 5), checking: [])
    package static let scenarios = [standard, animation]
}
