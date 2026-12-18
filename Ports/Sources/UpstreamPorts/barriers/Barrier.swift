// Processes arrive at a barrier and are released together.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/barriers/Barrier.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct BarrierModel {
    package enum Location: String, CaseIterable {
        case arriving = "b0"
        case waiting = "b1"
    }

    @TLAName("N") package let processCount: Int
    var processes: ClosedRange<Int> { 1...processCount }

    @TLAName("pc") private(set) package var locations: [Int: Location]

    init(processCount: Int) {
        self.processCount = processCount
        locations = Dictionary(uniqueKeysWithValues: (1...processCount).map { process in (process, Location.arriving) })
    }

    @TLAName("b0") @Action mutating func arrive(@In(\Self.processes) process: Int) throws {
        try require(locations[process]! == .arriving)
        locations[process] = .waiting
    }

    @TLAName("b1") @Action mutating func release() throws {
        try require(processes.allSatisfy { process in locations[process]! == .waiting })
        locations = Dictionary(uniqueKeysWithValues: processes.map { process in (process, Location.arriving) })
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(locations.keys) == Set(processes)
            && processes.allSatisfy { process in locations[process]! == .arriving || locations[process]! == .waiting }
    }

    @TLAName("BarrierProperty") @Temporal var barrierProperty: TemporalProperty {
        .alwaysStep(on: locations) { before, after in
            processes.allSatisfy { p in
                processes.allSatisfy { q in
                    before[p]! != .arriving || before[q]! != .waiting || after[q]! == .waiting
                }
            }
        }
    }
}

package enum BarrierChecks {
    package typealias Run = BarrierModel.Machine.ValidationScenario

    package static var safety: Run { run("APBarrier", processCount: 6, checking: [.TypeOK]) }
    package static var twoProcessSafety: Run { run("TwoProcessSafety", processCount: 2, checking: [.TypeOK]) }
    package static var twoProcessRelease: Run { run("TwoProcessRelease", processCount: 2, checking: [.TypeOK, .BarrierProperty]) }
    package static var release: Run { run("Barrier", processCount: 6, checking: [.TypeOK, .BarrierProperty]) }

    private static func run(_ name: String, processCount: Int, checking: Set<BarrierModel.Machine.Property>) -> Run {
        .run(name, configuration: .init(processCount: processCount), checking: checking)
    }
}
