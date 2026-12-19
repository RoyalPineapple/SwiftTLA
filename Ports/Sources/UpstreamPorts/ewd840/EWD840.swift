// A token travels around a ring to detect when computation has ended despite messages between
// nodes.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/ewd840/EWD840.tla

import SwiftTLA
import SwiftTLAMacros

/// Dijkstra's termination detector from EWD 840.
@TLAName("EWD840") @TLAModel
package struct EWD840Model {
    package enum Color: String, CaseIterable {
        case white
        case black
    }

    @TLAName("N") package let nodeCount: Int

    private(set) package var active: [Int: Bool]
    private(set) package var color: [Int: Color]
    private(set) package var tpos: Int
    private(set) package var tcolor: Color = .black

    init(nodeCount: Int) {
        self.nodeCount = nodeCount
        active = #anyOf(Dictionary.all(from: 0..<nodeCount, to: [true, false]))
        color = #anyOf(Dictionary.all(from: 0..<nodeCount, to: Color.allCases))
        tpos = #anyOf(0..<nodeCount)
    }

    var nodes: Range<Int> { 0..<nodeCount }
    @Assumption var validPopulation: Bool { nodeCount > 0 }

    @TLAName("InitiateProbe") @Action mutating func initiateProbe() throws {
        try #when(tpos == 0 && (tcolor == .black || color[0]! == .black))
        tpos = nodeCount - 1
        tcolor = .white
        color[0] = .white
    }

    @TLAName("PassToken") @Action mutating func passToken(@In(\Self.nodes) i: Int) throws {
        try #when(i != 0 && tpos == i && (!active[i]! || color[i]! == .black || tcolor == .black))
        tpos = i - 1
        tcolor = color[i]! == .black ? .black : tcolor
        color[i] = .white
    }

    @Fairness var probing: FairnessRule<Action> { .weak(anyOf: [.initiateProbe, .passToken]) }

    @TLAName("SendMsg") @Action mutating func sendMessage(@In(\Self.nodes) i: Int) throws {
        try #when(active[i]!)
        let recipient = try #oneOf(nodes)
        try #when(recipient != i)
        active[recipient] = true
        if recipient > i { color[i] = .black }
    }

    @TLAName("Deactivate") @Action mutating func deactivate(@In(\Self.nodes) i: Int) throws {
        try #when(active[i]!)
        active[i] = false
    }

    var terminationDetected: Bool { tpos == 0 && tcolor == .white && color[0]! == .white && !active[0]! }
    var terminated: Bool { nodes.allSatisfy { node in !active[node]! } }
    var inductiveInvariant: Bool {
        nodes.allSatisfy { node in tpos >= node || !active[node]! }
            || (0...tpos).contains { node in color[node]! == Color.black }
            || tcolor == .black
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(active.keys) == Set(nodes) && Set(color.keys) == Set(nodes)
            && nodes.allSatisfy { node in Set([true, false]).contains(active[node]!) && Color.allCases.contains(color[node]!) }
            && nodes.contains(tpos)
    }
    @TLAName("TerminationDetection") @Invariant var detectsOnlyTermination: Bool { !terminationDetected || terminated }
    @TLAName("Inv") @Invariant var invariant: Bool { inductiveInvariant }
    // The upstream JSON trace/exit effect belongs to validation.
    @TLAName("JsonInv") @Invariant var jsonInvariant: Bool { inductiveInvariant }
    @TLAName("Liveness") @Temporal var liveness: TemporalProperty { .leadsTo(terminated, terminationDetected) }

    @TLAName("TDSpec") @Refinement var terminationReference: (
        configuration: SyncTerminationDetectionModel.Configuration, state: SyncTerminationDetectionModel.State
    ) {
        (configuration: .init(nodeCount: nodeCount), state: .init(active: active, terminationDetected: terminationDetected))
    }
}

package enum EWD840Checks {
    package typealias Run = EWD840Model.Machine.ValidationScenario

    package static var ewd840: Run {
        .run("EWD840",
                 configuration: .init(nodeCount: 3),
                 checking: [.TypeOK, .TerminationDetection, .Inv, .Liveness, .TDSpec],
                 deadlock: nil)
    }

    package static var apewd840: Run {
        .run("APEWD840",
                 configuration: .init(nodeCount: 3),
                 checking: [.TypeOK, .TerminationDetection],
                 deadlock: nil)
    }

    package static var ewd840_json: Run {
        .run("EWD840_json",
                 configuration: .init(nodeCount: 4),
                 checking: [.JsonInv],
                 deadlock: nil)
    }

    package static var scenarios: [Run] { [ewd840, apewd840, ewd840_json] }
}
