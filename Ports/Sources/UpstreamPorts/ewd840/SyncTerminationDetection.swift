// Processes wake and terminate while a synchronous detector checks for completion.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/ewd840/SyncTerminationDetection.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/ewd840/SyncTerminationDetection.tla, SyncTerminationDetection.cfg.
@TLAModel
package struct SyncTerminationDetectionModel {
    @TLAName("N") package let nodeCount: Int
    var nodes: Range<Int> { 0..<nodeCount }

    package var active: [Int: Bool]
    package var terminationDetected: Bool

    init(nodeCount: Int) {
        self.nodeCount = nodeCount
        active = oneOf(Dictionary.all(from: 0..<nodeCount, to: [true, false]))
        terminationDetected = oneOf([false, active.values.allSatisfy { !$0 }])
    }

    var terminated: Bool { nodes.allSatisfy { !active[$0]! } }

    @Action("Terminate") mutating func terminate(@In(\Self.nodes) node: Int) {
        require(active[node]!)
        active[node] = false
        let detected = oneOf([terminationDetected, terminated])
        terminationDetected = detected
    }

    @Action("Wakeup") mutating func wakeUp(@In(\Self.nodes) node: Int, @In(\Self.nodes) destination: Int) {
        require(active[node]!)
        active[destination] = true
    }

    @Action("DetectTermination", fairness: .weak) mutating func detectTermination() {
        require(terminated)
        terminationDetected = true
    }

    @Invariant("TypeOK") var typeOK: Bool {
        Dictionary.all(from: nodes, to: [true, false]).contains(active)
    }

    @Invariant("TDCorrect") var detectionIsCorrect: Bool { !terminationDetected || terminated }

    @Temporal("Quiescence") var quiescence: TemporalProperty {
        .alwaysStep(on: terminated) { before, after in !before || after }
    }

    @Temporal("Liveness") var liveness: TemporalProperty { .leadsTo(terminated, terminationDetected) }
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
