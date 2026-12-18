// Each process raises a flag in two steps. A neighbor reading during the write may see either value.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/TeachingConcurrency/SimpleRegular.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("SimpleRegular") @TLAModel
package struct TeachingSimpleRegularModel {
    @TLAName("N") package let processCount: Int
    @TLAName("x") private(set) package var flags: [Int: Set<Int>]
    @TLAName("y") private(set) package var observations: [Int: Int]

    var processes: Range<Int> { 0..<processCount }
    var everyoneFinished: Bool { processes.allSatisfy { process in position[process] == .finished } }
    var someoneSawFlag: Bool { processes.contains { process in observations[process]! == 1 } }

    init(processCount: Int) {
        self.processCount = processCount
        flags = Dictionary(uniqueKeysWithValues: (0..<processCount).map { process in (process, Set([0])) })
        observations = Dictionary(uniqueKeysWithValues: (0..<processCount).map { process in (process, 0) })
    }

    @Assumption var validPopulation: Bool { processCount > 0 }

    @TLAName("SimpleRegular") @Process
    private static func run(@In(\Self.processes) process: Int) async throws {
        try await beginWrite(process)
        try await finishWrite(process)
        try await readPredecessor(process)
    }

    @TLAName("a1")
    @Step private mutating func beginWrite(_ process: Int) {
        flags[process] = Set([0, 1])
    }

    @TLAName("a2")
    @Step private mutating func finishWrite(_ process: Int) {
        flags[process] = Set([1])
    }

    @TLAName("b")
    @Step private mutating func readPredecessor(_ process: Int) throws {
        let predecessor = process == 0 ? processCount - 1 : process - 1
        let observed = try #oneOf(flags[predecessor]!)
        observations[process] = observed
    }

    var correctOutcome: Bool { !everyoneFinished || someoneSawFlag }

    @TLAName("PCorrect") @Invariant var pCorrect: Bool { correctOutcome }

    var wellTyped: Bool {
        Set(flags.keys) == Set(processes) && Set(observations.keys) == Set(processes)
            && positionDomain == Set(processes)
            && processes.allSatisfy { process in
                (position[process] == .beginWrite
                    || position[process] == .finishWrite
                    || position[process] == .readPredecessor
                    || position[process] == .finished)
                    && !flags[process]!.isEmpty && flags[process]!.isSubset(of: Set([0, 1]))
                    && (0...1).contains(observations[process]!)
            }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool { wellTyped }

    @TLAName("Inv") @Invariant var invariant: Bool {
        wellTyped && processes.allSatisfy { process in
            (position[process] != .readPredecessor && position[process] != .finished) || flags[process]! == Set([1])
        } && correctOutcome
    }
}

package enum TeachingSimpleRegularChecks {
    package typealias Run = TeachingSimpleRegularModel.Machine.ValidationScenario

    package static let published = Run.run("simpleRegularValidation", label: "SimpleRegular", configuration: .init(processCount: 8), checking: [.Inv, .PCorrect, .TypeOK])

    package static let fourProcesses = Run.run("FourProcesses", configuration: .init(processCount: 4), checking: [.Inv, .PCorrect, .TypeOK])
}
