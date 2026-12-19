// Nodes can send messages to any node. Termination requires every node to be inactive with no messages pending.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/ewd998/AsyncTerminationDetection.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/ewd998/AsyncTerminationDetection.tla and its N = 4 configuration.
@TLAName("AsyncTerminationDetection") @TLAModel
package struct EWD998TerminationModel {
    @TLAName("N") package let nodeCount: Int

    private(set) package var active: [Int: Bool]
    @TLAName("pending") private(set) package var pendingMessages: [Int: Int]
    private(set) package var terminationDetected: Bool

    init(nodeCount: Int) {
        self.nodeCount = nodeCount
        active = #anyOf(Dictionary.all(from: 0..<nodeCount, to: [true, false]))
        pendingMessages = Dictionary(uniqueKeysWithValues: (0..<nodeCount).map { node in (node, 0) })
        terminationDetected = #anyOf([false, active.values.allSatisfy { !$0 }])
    }

    var nodes: Range<Int> { 0..<nodeCount }
    var terminated: Bool { nodes.allSatisfy { node in !active[node]! && pendingMessages[node]! == 0 } }

    @Assumption var positiveNodeCount: Bool { nodeCount > 0 }
    @Constraint var boundedPendingMessages: Bool { nodes.allSatisfy { node in pendingMessages[node]! <= 3 } }

    @TLAName("Terminate") @Action mutating func deactivateNode(@In(\Self.nodes) node: Int) throws {
        try #when(active[node]!)
        active[node] = false
        let detected = try #oneOf([terminationDetected, terminated])
        terminationDetected = detected
    }

    @TLAName("SendMsg") @Action mutating func sendMessage(@In(\Self.nodes) sender: Int, @In(\Self.nodes) receiver: Int) throws {
        try #when(active[sender]!)
        pendingMessages[receiver] = pendingMessages[receiver]! + 1
    }

    @TLAName("RcvMsg") @Action mutating func receiveMessage(@In(\Self.nodes) node: Int) throws {
        try #when(pendingMessages[node]! > 0)
        active[node] = true
        pendingMessages[node] = pendingMessages[node]! - 1
    }

    @Fair @TLAName("DetectTermination") @Action mutating func detectTermination() throws {
        try #when(terminated)
        terminationDetected = true
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(active.keys) == Set(nodes) && nodes.allSatisfy { node in Set([true, false]).contains(active[node]!) }
            && nodes.allSatisfy { node in pendingMessages[node]! >= 0 }
    }

    @TLAName("Safe") @Invariant var safe: Bool { !terminationDetected || terminated }

    @TLAName("Quiescence") @Temporal var quiescence: TemporalProperty {
        .alwaysStep(on: terminated) { before, after in !before || after }
    }

    @TLAName("Live") @Temporal var live: TemporalProperty { .leadsTo(terminated, terminationDetected) }
}

package enum EWD998TerminationChecks {
    package typealias Run = EWD998TerminationModel.Machine.ValidationScenario

    package static var asyncTerminationDetection: Run {
        .run("AsyncTerminationDetection",
                 configuration: .init(nodeCount: 4),
                 checking: [.TypeOK, .Safe, .Quiescence, .Live])
    }
}
