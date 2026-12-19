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
        try #when(locations[process]! == .arriving)
        locations[process] = .waiting
    }

    @TLAName("b1") @Action mutating func release() throws {
        try #when(processes.allSatisfy { process in locations[process]! == .waiting })
        locations = Dictionary(uniqueKeysWithValues: processes.map { process in (process, Location.arriving) })
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(locations.keys) == Set(processes)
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
