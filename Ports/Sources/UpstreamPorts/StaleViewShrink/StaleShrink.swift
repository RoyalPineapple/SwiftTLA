// Nodes decide whether to give up a resource using snapshots up to L ticks old.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/StaleViewShrink/StaleShrink.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct StaleShrink {
    /// What a node saw at a past tick: who held the resource and who had announced.
    package struct PastView: Hashable, Sendable {
        let holders: Set<Int>
        let announcers: Set<Int>
    }

    /// Which announcers a node discounts on a recheck.
    package enum Rule: String, CaseIterable, Sendable {
        case patient
        case tieBreak = "tb"
    }

    @TLAName("Nodes") package let nodes: Set<Int>
    @TLAName("R") package let minimumHolders: Int
    @TLAName("L") package let maximumLag: Int
    @TLAName("D") package let waitTicks: Int
    @TLAName("Rule") package let rule: Rule

    private(set) package var now = 0
    private(set) package var holds: Set<Int>
    private(set) package var intent: TotalMap<Int, Int>
    private(set) package var announced: Set<Int> = []
    private(set) package var snapshots: [PastView] = []

    init(nodes: Set<Int>, minimumHolders: Int, maximumLag: Int, waitTicks: Int, rule: Rule) {
        self.nodes = nodes
        self.minimumHolders = minimumHolders
        self.maximumLag = maximumLag
        self.waitTicks = waitTicks
        self.rule = rule
        holds = nodes
        intent = TotalMap(keys: nodes, repeating: 0)
    }

    var isPatient: Bool { rule == .patient }
    var announcementWindow: Int { waitTicks + 2 * maximumLag + 1 }
    var horizon: Int { announcementWindow + waitTicks + 2 + (isPatient ? nodes.count * (announcementWindow + 1) : 0) }

    @Assumption var validNodes: Bool { !nodes.isEmpty && nodes.allSatisfy { $0 >= 0 } }
    @Assumption var validBounds: Bool { minimumHolders >= 0 && maximumLag > 0 && waitTicks > 0 }
    @Assumption var validRule: Bool { isPatient || rule == .tieBreak }

    @TLAName("Announce") @Action mutating func announce(@In(\Self.nodes) node: Int) throws {
        try #when(now < announcementWindow && holds.contains(node) && !announced.contains(node))
        intent[node] = now + waitTicks
        announced.insert(node)
    }

    @TLAName("Recheck") @Action mutating func recheck(@In(\Self.nodes) node: Int) throws {
        try #when(holds.contains(node) && intent[node] == now && intent[node] != 0)
        let age = try #oneOf(1...maximumLag)
        let view = now >= age ? snapshots[snapshots.count - age] : PastView(holders: nodes, announcers: Set<Int>())
        let holders = view.holders.subtracting([node])
        let announcers = view.announcers
        let lowerIDs = announcers.filter { $0 < node }
        let higherIDs = announcers.filter { $0 > node }
        // V3 discounts lower IDs only. V6 discounts every other announcer.
        let discounted = isPatient ? announcers.subtracting([node]) : lowerIDs
        let canLeave = holders.subtracting(discounted).count >= minimumHolders
        let shouldWait = isPatient && !canLeave && !higherIDs.isEmpty && lowerIDs.isEmpty
        if canLeave { holds.remove(node) }
        intent[node] = shouldWait ? now + 1 : 0
    }

    @TLAName("AdvanceTime") @Action mutating func advanceTime() throws {
        try #when(now < horizon)
        try #when(holds.allSatisfy { node in intent[node] != now || intent[node] == 0 })
        let announcers = nodes.filter { node in intent[node] != 0 }
        snapshots.append(PastView(holders: holds, announcers: announcers))
        if snapshots.count > maximumLag { snapshots.remove(at: 0) }
        now += 1
    }

    @TLAName("Done") @Action mutating func done() throws { try #when(now == horizon) }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        now >= 0 && now <= horizon && holds.isSubset(of: nodes) && announced.isSubset(of: nodes)
            && Set(intent.keys) == nodes && nodes.allSatisfy { node in intent[node] >= 0 && intent[node] <= horizon + waitTicks }
            && snapshots.count <= maximumLag && snapshots.allSatisfy { view in
                view.holders.isSubset(of: nodes) && view.announcers.isSubset(of: nodes)
            }
    }
    @TLAName("Safety") @Invariant var safety: Bool { holds.count >= minimumHolders }
    @TLAName("Progress") @Invariant var progress: Bool {
        now != horizon || announced.isEmpty || nodes.count <= minimumHolders || holds != nodes
    }
}

package enum StaleShrinkChecks {
    package typealias Run = StaleShrink.Machine.ValidationScenario

    private static func run(_ name: String, waitTicks: Int, rule: StaleShrink.Rule, losesSafety: Bool) -> Run {
        .run(name, configuration: .init(nodes: [1, 2, 3, 4], minimumHolders: 1, maximumLag: 2, waitTicks: waitTicks, rule: rule),
             checking: losesSafety ? [.TypeOK, .Progress] : [.TypeOK, .Safety, .Progress],
             expectingViolations: losesSafety ? [.Safety] : [])
    }

    package static let patient = run("StaleShrink", waitTicks: 2, rule: .patient, losesSafety: false)
    package static let patientWait = run("StaleShrinkV6Wait2x", waitTicks: 4, rule: .patient, losesSafety: false)
    package static let cascade = run("StaleShrinkV3Cascade", waitTicks: 4, rule: .tieBreak, losesSafety: true)
    package static let tooShort = run("StaleShrinkV6TooShort", waitTicks: 1, rule: .patient, losesSafety: true)
    package static let scenarios = [patient, patientWait, cascade, tooShort]
}
