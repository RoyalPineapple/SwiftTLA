// Prisoners signal visits with two switches so a designated counter can count the group.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/Prisoners/Prisoners.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/Prisoners/Prisoners.tla, Prisoners.cfg.
@TLAName("Prisoners") @TLAModel
package struct PrisonersModel {
    package enum PrisonerID: CaseIterable {
        case p1, p2, p3, p4
    }

    @TLAName("Prisoner") package let prisoners: Set<PrisonerID>
    @TLAName("Counter") package let designatedCounter: PrisonerID

    private(set) package var switchAUp: Bool = #anyOf([false, true])
    private(set) package var switchBUp: Bool = #anyOf([false, true])
    private(set) package var timesSwitched: [PrisonerID: Int]
    private(set) package var count = 0

    var otherPrisoners: Set<PrisonerID> { prisoners.subtracting(Set([designatedCounter])) }
    var done: Bool { count == 2 * (prisoners.count - 1) }

    init(prisoners: Set<PrisonerID>, designatedCounter: PrisonerID) {
        self.prisoners = prisoners
        self.designatedCounter = designatedCounter
        timesSwitched = Dictionary(uniqueKeysWithValues: prisoners.subtracting(Set([designatedCounter])).map { prisoner in
            (prisoner, 0)
        })
    }

    @Assumption var validPopulation: Bool { prisoners.contains(designatedCounter) && prisoners.count > 1 }

    @Fair @TLAName("CounterStep") @Action mutating func countSignalOrFlipSwitchB() {
        if switchAUp {
            switchAUp = false
            count += 1
        } else {
            switchBUp = !switchBUp
        }
    }

    @Fair(.each) @TLAName("NonCounterStep") @Action
    mutating func signalCounterOrFlipSwitchB(@In(\Self.otherPrisoners) prisoner: PrisonerID) {
        if !switchAUp && timesSwitched[prisoner]! < 2 {
            switchAUp = true
            timesSwitched[prisoner] = timesSwitched[prisoner]! + 1
        } else {
            switchBUp = !switchBUp
        }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(timesSwitched.keys) == otherPrisoners && otherPrisoners.allSatisfy { prisoner in (0...2).contains(timesSwitched[prisoner]!) }
            && (0...(2 * prisoners.count - 1)).contains(count)
    }

    static func sum(_ counts: [PrisonerID: Int], _ members: Set<PrisonerID>) -> Int {
        func total(_ remaining: Set<PrisonerID>) -> Int {
            guard !remaining.isEmpty else { return 0 }
            let prisoner = #choose(from: remaining) { _ in true }
            return counts[prisoner]! + total(remaining.subtracting(Set([prisoner])))
        }
        return total(members)
    }

    @TLAName("CountInvariant") @Invariant var countInvariant: Bool {
        let total = Self.sum(timesSwitched, otherPrisoners)
        let oneIfUp = switchAUp ? 1 : 0
        return Set([total - oneIfUp, total - oneIfUp + 1]).contains(count)
    }

    @TLAName("Safety") @Temporal var safety: TemporalProperty {
        .always(!done || otherPrisoners.allSatisfy { prisoner in timesSwitched[prisoner]! > 0 })
    }

    @TLAName("Liveness") @Temporal var liveness: TemporalProperty { .eventually(done) }
}

package enum PrisonersChecks {
    package typealias Run = PrisonersModel.Machine.ValidationScenario

    package static let prisoners = run("Prisoners", .init(prisoners: [.p1, .p2, .p3, .p4], designatedCounter: .p1))
    package static let twoPrisoners = run("TwoPrisoners", .init(prisoners: [.p3, .p4], designatedCounter: .p4))

    private static func run(_ name: String, _ configuration: PrisonersModel.Configuration) -> Run {
        .run(name, configuration: configuration, checking: [.TypeOK, .CountInvariant, .Safety, .Liveness])
    }
}
