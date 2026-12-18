// Odd seats take the left fork first and even seats take the right. Each philosopher has one strong fairness obligation.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/DiningPhilosophers/DiningPhilosophers.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("DiningPhilosophers") @TLAModel
package struct ForkOrdering {
    @TLAName("N") package let seatCount: Int

    var seats: ClosedRange<Int> { 1...seatCount }

    @Assumption var positiveSeatCount: Bool { seatCount > 0 }
    @Assumption var distinctForks: Bool {
        seats.allSatisfy { seat in seats.contains(seat % seatCount + 1) && seat % seatCount + 1 != seat }
    }
    @Assumption var forksCovered: Bool {
        Set(seats.map { seat in seat % seatCount + 1 }) == Set(seats)
    }

    @TLAName("philosophers") private(set) package var held: [Int: Set<Int>]
    @TLAName("forks") private(set) package var available: Set<Int>

    init(seatCount: Int) {
        self.seatCount = seatCount
        held = Dictionary(uniqueKeysWithValues: (1...seatCount).map { seat in (seat, Set<Int>()) })
        available = Set(1...seatCount)
    }

    // A seat's number is also the number of its left fork.
    @TLAName("TakeLeft") @Action mutating func takeLeft(@In(\Self.seats) seat: Int) throws {
        let right = seat % seatCount + 1
        try #when(seat % 2 != 0 || held[seat]! == Set([right]))
        try #when(available.contains(seat))
        available.remove(seat)
        held[seat] = held[seat]!.union(Set([seat]))
    }

    @TLAName("TakeRight") @Action mutating func takeRight(@In(\Self.seats) seat: Int) throws {
        let right = seat % seatCount + 1
        try #when(seat % 2 != 1 || held[seat]! == Set([seat]))
        try #when(available.contains(right))
        available.remove(right)
        held[seat] = held[seat]!.union(Set([right]))
    }

    @TLAName("Release") @Action mutating func release(@In(\Self.seats) seat: Int) throws {
        let both = Set([seat, seat % seatCount + 1])
        try #when(held[seat]! == both)
        available.formUnion(both)
        held[seat] = Set<Int>()
    }

    @Fairness func progress(@In(\Self.seats) seat: Int) -> FairnessRule<Action> {
        .strong(anyOf: [.takeLeft(seat: seat), .takeRight(seat: seat), .release(seat: seat)])
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(held.keys) == Set(seats) && seats.allSatisfy { seat in held[seat]!.isSubset(of: seats) }
            && available.isSubset(of: seats)
    }

    @TLAName("NoDeadlock") @Invariant var noDeadlock: Bool {
        seats.contains { seat in
            isEnabled(.action(.takeLeft(seat: seat))) || isEnabled(.action(.takeRight(seat: seat)))
                || isEnabled(.action(.release(seat: seat)))
        }
    }

    @TLAName("NoLivelock") @Temporal var noLivelock: TemporalProperty {
        .alwaysEventually(seats.contains { seat in held[seat]!.count == 2 })
    }

    @TLAName("NoStarvation") @Temporal func noStarvation(@In(\Self.seats) seat: Int) -> TemporalProperty {
        .alwaysEventually(held[seat]!.count == 2)
    }
}

package enum ForkOrderingChecks {
    package typealias Run = ForkOrdering.Machine.ValidationScenario

    package static let standard = Run.run("Standard", configuration: .init(seatCount: 5),
        checking: [.TypeOK, .NoDeadlock, .NoLivelock, .NoStarvation])
    package static let animation = Run.run("Animation", configuration: .init(seatCount: 5), checking: [])
    package static let scenarios = [standard, animation]
}
