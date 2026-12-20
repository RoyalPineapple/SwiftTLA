// A token travels around a ring to detect when computation has ended despite messages between
// nodes.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/ewd840/EWD840.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("EWD840") @TLAModel
package struct EWD840Model {
    package enum Color: String, CaseIterable {
        case white
        case black
    }

    @TLAName("N") package let nodeCount: Int

    private(set) package var active: TotalMap<Int, Bool>
    private(set) package var color: TotalMap<Int, Color>
    @TLAName("tpos") private(set) package var tokenPosition: Int
    @TLAName("tcolor") private(set) package var tokenColor: Color = .black

    init(nodeCount: Int) {
        self.nodeCount = nodeCount
        active = #anyOf(TotalMap.all(from: 0..<nodeCount, to: [true, false]))
        color = #anyOf(TotalMap.all(from: 0..<nodeCount, to: Color.allCases))
        tokenPosition = #anyOf(0..<nodeCount)
    }

    var nodes: Range<Int> { 0..<nodeCount }
    @Assumption var validPopulation: Bool { nodeCount > 0 }

    @TLAName("InitiateProbe") @Action mutating func initiateProbe() throws {
        try #when(tokenPosition == 0 && (tokenColor == .black || color[0] == .black))
        tokenPosition = nodeCount - 1
        tokenColor = .white
        color[0] = .white
    }

    @TLAName("PassToken") @Action mutating func passToken(@In(\Self.nodes) node: Int) throws {
        try #when(node != 0 && tokenPosition == node)
        try #when(!active[node] || color[node] == .black || tokenColor == .black)
        tokenPosition = node - 1
        if color[node] == .black { tokenColor = .black }
        color[node] = .white
    }

    @Fairness var probing: FairnessRule<Action> { .weak(anyOf: [.initiateProbe, .passToken]) }

    @TLAName("SendMsg") @Action mutating func sendMessage(@In(\Self.nodes) sender: Int) throws {
        try #when(active[sender])
        let recipient = try #oneOf(nodes)
        try #when(recipient != sender)
        active[recipient] = true
        if recipient > sender { color[sender] = .black }
    }

    @TLAName("Deactivate") @Action mutating func deactivate(@In(\Self.nodes) node: Int) throws {
        try #when(active[node])
        active[node] = false
    }

    var terminationDetected: Bool { tokenPosition == 0 && tokenColor == .white && color[0] == .white && !active[0] }
    var terminated: Bool { active.values.allSatisfy { !$0 } }
    var inductiveInvariant: Bool {
        nodes.allSatisfy { node in tokenPosition >= node || !active[node] }
            || (0...tokenPosition).contains { node in color[node] == .black }
            || tokenColor == .black
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(active.keys) == Set(nodes) && Set(color.keys) == Set(nodes) && nodes.contains(tokenPosition)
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
