// Processes wake and terminate while a synchronous detector checks for completion.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/ewd840/SyncTerminationDetection.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/ewd840/SyncTerminationDetection.tla, SyncTerminationDetection.cfg.
@TLAModel
package struct SyncTerminationDetectionModel {
    @TLAName("N") package let nodeCount: Int
    var nodes: Range<Int> { 0..<nodeCount }

    private(set) package var active: [Int: Bool]
    private(set) package var terminationDetected: Bool

    init(nodeCount: Int) {
        self.nodeCount = nodeCount
        active = #anyOf(Dictionary.all(from: 0..<nodeCount, to: [true, false]))
        terminationDetected = #anyOf([false, active.values.allSatisfy { !$0 }])
    }

    var terminated: Bool { nodes.allSatisfy { !active[$0]! } }

    @TLAName("Terminate") @Action mutating func terminate(@In(\Self.nodes) node: Int) throws {
        try #when(active[node]!)
        active[node] = false
        let detected = try #oneOf([terminationDetected, terminated])
        terminationDetected = detected
    }

    @TLAName("Wakeup") @Action mutating func wakeUp(@In(\Self.nodes) node: Int, @In(\Self.nodes) destination: Int) throws {
        try #when(active[node]!)
        active[destination] = true
    }

    @Fair @TLAName("DetectTermination") @Action mutating func detectTermination() throws {
        try #when(terminated)
        terminationDetected = true
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(active.keys) == Set(nodes) && nodes.allSatisfy { node in Set([true, false]).contains(active[node]!) }
    }

    @TLAName("TDCorrect") @Invariant var detectionIsCorrect: Bool { !terminationDetected || terminated }

    @TLAName("Quiescence") @Temporal var quiescence: TemporalProperty {
        .alwaysStep(on: terminated) { before, after in !before || after }
    }

    @TLAName("Liveness") @Temporal var liveness: TemporalProperty { .leadsTo(terminated, terminationDetected) }
}

package enum SyncTerminationDetectionChecks {
    package typealias Run = SyncTerminationDetectionModel.Machine.ValidationScenario

    package static var syncTerminationDetection: Run {
        .run("SyncTerminationDetection",
                 configuration: .init(nodeCount: 7),
                 checking: [.TypeOK, .TDCorrect, .Quiescence, .Liveness])
    }

    package static var apSyncTerminationDetection: Run {
        .run("APSyncTerminationDetection", configuration: .init(nodeCount: 7), checking: [.TypeOK, .TDCorrect], behavior: .initialAndNext)
    }

    package static var scenarios: [Run] { [syncTerminationDetection, apSyncTerminationDetection] }
}
