// These configurations compare parallel jug moves with the variant that freezes moves.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/DieHard/DieHardest.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("DieHardestParallel") @TLAModel
package struct DieHardestParallelModel {
    @TLAName("Capacities")
    package let capacities: [TotalMap<Jug, Int>]
    @TLAName("Goal") package let goal: Int
    @TLAName("Freeze") package let freeze: Bool

    /// The jugs of the port's configurations, spelled as upstream's strings.
    package enum Jug: String, CaseIterable, Sendable {
        case j1, j2
    }

    enum JugOperation: CaseIterable {
        case fill, empty, pour
    }

    private(set) package var c1: TotalMap<Jug, Int>
    private(set) package var c2: TotalMap<Jug, Int>
    private(set) package var s1: Int = 0
    private(set) package var s2: Int = 0

    var firstCapacities: TotalMap<Jug, Int> { capacities[0] }
    var secondCapacities: TotalMap<Jug, Int> { capacities[1] }

    init(capacities: [TotalMap<Jug, Int>], goal: Int, freeze: Bool) {
        self.capacities = capacities
        self.goal = goal
        self.freeze = freeze
        c1 = TotalMap(keys: capacities[0].keys, repeating: 0)
        c2 = TotalMap(keys: capacities[1].keys, repeating: 0)
    }

    @TLAName("NextParallel") @Action mutating func nextParallel() throws {
        try #when(!freeze)
        let first = try #oneOf(Self.moves(firstCapacities))
        let second = try #oneOf(Self.moves(secondCapacities))
        c1 = Self.jugs(c1, after: first, capacities: firstCapacities)
        c2 = Self.jugs(c2, after: second, capacities: secondCapacities)
    }

    /// A copy that holds the goal stays as it is.
    @TLAName("NextParallelFreeze") @Action mutating func nextParallelFreeze() throws {
        try #when(freeze)
        let first = try #oneOf(Self.moves(firstCapacities))
        let second = try #oneOf(Self.moves(secondCapacities))
        if !c1.values.contains(goal) {
            c1 = Self.jugs(c1, after: first, capacities: firstCapacities)
        }
        if !c2.values.contains(goal) {
            c2 = Self.jugs(c2, after: second, capacities: secondCapacities)
        }
    }

    /// Fill or empty `jug`, or pour it into `destination`, another jug.
    struct Move: Hashable, Sendable {
        let jug: String
        let operation: JugOperation
        let destination: String
    }

    /// Every move on jugs of these capacities. Filling and emptying name their own jug as the destination.
    private static func moves(_ capacities: TotalMap<String, Int>) -> Set<Move> {
        let names = Set(capacities.keys)
        return Set(names.flatMap { jug in
            Set([Move(jug: jug, operation: .fill, destination: jug), Move(jug: jug, operation: .empty, destination: jug)])
                .union(Set(names.subtracting([jug]).map { other in Move(jug: jug, operation: .pour, destination: other) }))
        })
    }

    /// The jugs after `move`. A pour stops when its jug is empty or its destination full.
    private static func jugs(_ jugs: TotalMap<String, Int>, after move: Move, capacities: TotalMap<String, Int>) -> TotalMap<String, Int> {
        let poured = min(jugs[move.jug], capacities[move.destination] - jugs[move.destination])
        return TotalMap(keys: capacities.keys) { name in
            move.operation == .fill ? (name == move.jug ? capacities[name] : jugs[name])
                : move.operation == .empty ? (name == move.jug ? 0 : jugs[name])
                : name == move.jug ? jugs[name] - poured
                : name == move.destination ? jugs[name] + poured : jugs[name]
        }
    }

    @TLAName("NotSolved") @Invariant var notSolved: Bool {
        !(c1.values.contains(goal) && c2.values.contains(goal))
    }
}
