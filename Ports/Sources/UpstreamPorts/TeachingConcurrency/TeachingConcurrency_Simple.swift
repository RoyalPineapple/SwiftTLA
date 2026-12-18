// Each process raises its flag, then reads its predecessor’s flag. At least one process must see a raised flag.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/TeachingConcurrency/Simple.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("Simple") @TLAModel
package struct TeachingSimpleModel {
    @TLAName("N") package let processCount: Int
    @TLAName("x") private(set) package var flags: [Int: Int]
    @TLAName("y") private(set) package var observations: [Int: Int]

    var processes: Range<Int> { 0..<processCount }
    var everyoneFinished: Bool { processes.allSatisfy { process in position[process] == .finished } }
    var someoneSawFlag: Bool { processes.contains { process in observations[process]! == 1 } }

    init(processCount: Int) {
        self.processCount = processCount
        flags = Dictionary(uniqueKeysWithValues: (0..<processCount).map { process in (process, 0) })
        observations = Dictionary(uniqueKeysWithValues: (0..<processCount).map { process in (process, 0) })
    }

    @Assumption var validPopulation: Bool { processCount > 0 }

    @TLAName("Simple") @Process
    private static func run(@In(\Self.processes) process: Int) async throws {
        try await raiseFlag(process)
        try await readPredecessor(process)
    }

    @TLAName("a")
    @Step private mutating func raiseFlag(_ process: Int) {
        flags[process] = 1
    }

    @TLAName("b")
    @Step private mutating func readPredecessor(_ process: Int) {
        let predecessor = process == 0 ? processCount - 1 : process - 1
        observations[process] = flags[predecessor]!
    }

    var correctOutcome: Bool { !everyoneFinished || someoneSawFlag }

    @TLAName("PCorrect") @Invariant var pCorrect: Bool { correctOutcome }

    var wellTyped: Bool {
        Set(flags.keys) == Set(processes) && Set(observations.keys) == Set(processes)
            && positionDomain == Set(processes)
            && processes.allSatisfy { process in
                (position[process] == .raiseFlag
                    || position[process] == .readPredecessor
                    || position[process] == .finished)
                    && (0...1).contains(flags[process]!) && (0...1).contains(observations[process]!)
            }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool { wellTyped }

    @TLAName("Inv") @Invariant var invariant: Bool {
        wellTyped && processes.allSatisfy { process in position[process] == .raiseFlag || flags[process]! == 1 }
            && correctOutcome
    }
}

package enum TeachingSimpleChecks {
    package typealias Run = TeachingSimpleModel.Machine.ValidationScenario

    package static let published = Run.run("simpleValidation", label: "Simple", configuration: .init(processCount: 5), checking: [.Inv, .PCorrect, .TypeOK])

    package static let threeProcesses = Run.run("ThreeProcesses", configuration: .init(processCount: 3), checking: [.Inv, .PCorrect, .TypeOK])
}
