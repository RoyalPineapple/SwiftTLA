// Move one disk at a time until every disk is on the last tower.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/tower_of_hanoi/Hanoi.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct TowerOfHanoiModel: Sendable {
    package struct State { package var towers: [Int] }

    package enum Action: String, CaseIterable, Sendable { case moveTopDisk = "Next" }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "Hanoi") { scope in
            Import(FunctionsModule.module)
            let diskCount = scope.parameter(tlaName: "D", as: Int.self, in: Int.all)
            let pegCount = scope.parameter(tlaName: "N", as: Int.self, in: Int.all)
            let pegs = IntRange(1, through: pegCount)
            let diskRanks = IntRange(1, through: diskCount)
            let diskBits = SequenceMapping(length: diskCount) { rank in
                Fold(SequenceMapping(length: rank - 1) { _ in 2.expr }, startingWith: 1) { factor, total in
                    factor * total
                }
            }
            let allDisksMask = Fold(diskBits, startingWith: 0) { diskBit, total in diskBit + total }
            let state = State.initially(in: scope, towers: .value(SequenceMapping(length: pegCount) { peg in
                If(peg == 1, then: allDisksMask, else: 0)
            }))

            Do(Action.moveTopDisk) {
                With(diskRanks, pegs, pegs) { rank, sourcePeg, destinationPeg in
                    let diskBit = diskBits.at(rank)
                    Guard(sourcePeg != destinationPeg)
                    // Each disk is a single bit. A legal move leaves all smaller bits clear on both pegs.
                    Guard(state.towers.at(sourcePeg) % (2 * diskBit) == diskBit && state.towers.at(destinationPeg) % diskBit == 0)
                    state.towers.set(SequenceMapping(length: pegCount) { peg in
                        If(peg == sourcePeg, then: state.towers.at(peg) - diskBit,
                           else: If(peg == destinationPeg, then: state.towers.at(peg) + diskBit, else: state.towers.at(peg)))
                    })
                }
            }
            let conservesDisks = Invariant("Inv") {
                Fold(state.towers, startingWith: 0) { tower, total in tower + total } == allDisksMask
            }
            let validTowers = Invariant("TypeOK") {
                state.towers.allSatisfy { tower in tower >= 0 && tower <= allDisksMask }
            }
            // A counterexample to NotSolved is a solution: read its Next steps to see how the disks reached the last peg.
            let notSolved = Invariant("NotSolved") { state.towers.at(pegCount) != allDisksMask }

            Validation("FiveDisks") {
                Bind(diskCount, to: 5)
                Bind(pegCount, to: 3)
            }.checking(only: [notSolved]).expect(notSolved, .violated)
            Validation("FourPegs") {
                Bind(diskCount, to: 3)
                Bind(pegCount, to: 4)
            }.checking(only: [conservesDisks, validTowers, notSolved]).expect(notSolved, .violated)
        }
    }
}
