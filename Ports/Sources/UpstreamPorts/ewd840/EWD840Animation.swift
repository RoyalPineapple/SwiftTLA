// The animation records probe, token, message, and deactivation events in Dijkstra’s termination
// detector.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/ewd840/EWD840_anim.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "EWD840_anim")
package struct EWD840AnimationModel {
    package enum Color: String, CaseIterable {
        case white
        case black
    }

    package enum AnimationAction: String, CaseIterable {
        case initial = "init"
        case initiateProbe = "InitiateProbe"
        case passToken = "PassToken"
        case sendMessage = "SendMsg"
        case deactivate = "Deactivate"
    }

    package struct AnimationHistory: Hashable, Sendable {
        package let lastSender: Int
        package let lastRecipient: Int
        package let action: AnimationAction
    }

    @TLAName("N") package let nodeCount: Int

    private(set) package var active: [Int: Bool]
    private(set) package var color: [Int: Color]
    private(set) package var tpos: Int
    private(set) package var tcolor: Color = .black
    private(set) package var history: AnimationHistory = AnimationHistory(lastSender: 0, lastRecipient: 0, action: .initial)

    init(nodeCount: Int) {
        self.nodeCount = nodeCount
        active = anyOf(Dictionary.all(from: 0..<nodeCount, to: [true, false]))
        color = anyOf(Dictionary.all(from: 0..<nodeCount, to: Color.allCases))
        tpos = nodeCount - 1
    }

    var nodes: Range<Int> { 0..<nodeCount }
    @Assumption var validPopulation: Bool { nodeCount > 0 }

    @TLAName("AnimInitiateProbe") @Action mutating func animInitiateProbe() throws {
        try require(tpos == 0 && (tcolor == .black || color[0]! == .black))
        tpos = nodeCount - 1
        tcolor = .white
        color[0] = .white
        history = AnimationHistory(lastSender: history.lastSender, lastRecipient: history.lastRecipient, action: .initiateProbe)
    }

    @TLAName("AnimPassToken") @Action mutating func animPassToken(@In(\Self.nodes) i: Int) throws {
        try require(i != 0 && tpos == i && (!active[i]! || color[i]! == .black || tcolor == .black))
        tpos = i - 1
        tcolor = color[i]! == .black ? .black : tcolor
        color[i] = .white
        history = AnimationHistory(lastSender: history.lastSender, lastRecipient: history.lastRecipient, action: .passToken)
    }

    @Fairness var probing: FairnessRule<Action> { .weak(anyOf: [.animInitiateProbe, .animPassToken]) }

    @TLAName("AnimSendMsg") @Action mutating func animSendMsg(@In(\Self.nodes) i: Int) throws {
        try require(active[i]!)
        let recipient = try oneOf(nodes)
        try require(recipient != i)
        active[recipient] = true
        if recipient > i { color[i] = .black }
        history = AnimationHistory(lastSender: i, lastRecipient: recipient, action: .sendMessage)
    }

    @TLAName("AnimDeactivate") @Action mutating func animDeactivate(@In(\Self.nodes) i: Int) throws {
        try require(active[i]!)
        active[i] = false
        history = AnimationHistory(lastSender: history.lastSender, lastRecipient: history.lastRecipient, action: .deactivate)
    }

    var terminationDetected: Bool { tpos == 0 && tcolor == .white && color[0]! == .white && !active[0]! }
    @TLAName("AnimInv") @Invariant var animationLimit: Bool { !terminationDetected || Checking.level < 20 }
}

package enum EWD840AnimationChecks {
    package typealias Run = EWD840AnimationModel.Machine.ValidationScenario

    package static var ewd840_anim: Run {
        .run("EWD840_anim",
                 configuration: .init(nodeCount: 9),
                 checking: [],
                 expectingViolations: [.AnimInv],
                 deadlock: nil,
                 checkingMode: .simulation(traces: 100, maximumDepth: 100))
    }
}
