// Prisoners signal visits with two switches so a designated counter can count the group.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/Prisoners/Prisoners.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("Prisoners") @TLAModel
package struct PrisonersModel {
    package enum PrisonerID: CaseIterable {
        case p1, p2, p3, p4
    }

    @TLAName("Prisoner") package let prisoners: Set<PrisonerID>
    @TLAName("Counter") package let designatedCounter: PrisonerID

    private(set) package var switchAUp: Bool = #anyOf([false, true])
    private(set) package var switchBUp: Bool = #anyOf([false, true])
    private(set) package var timesSwitched: TotalMap<PrisonerID, Int>
    private(set) package var count = 0

    var otherPrisoners: Set<PrisonerID> { prisoners.subtracting([designatedCounter]) }
    var done: Bool { count == 2 * (prisoners.count - 1) }

    init(prisoners: Set<PrisonerID>, designatedCounter: PrisonerID) {
        self.prisoners = prisoners
        self.designatedCounter = designatedCounter
        timesSwitched = TotalMap(keys: prisoners.subtracting([designatedCounter]), repeating: 0)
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
        if !switchAUp && timesSwitched[prisoner] < 2 {
            switchAUp = true
            timesSwitched[prisoner] += 1
        } else {
            switchBUp = !switchBUp
        }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(timesSwitched.keys) == otherPrisoners && timesSwitched.values.allSatisfy { (0...2).contains($0) }
            && (0...(2 * prisoners.count - 1)).contains(count)
    }

    @TLAName("CountInvariant") @Invariant var countInvariant: Bool {
        let total = sum(timesSwitched, over: otherPrisoners)
        let lowest = switchAUp ? total - 1 : total
        return count == lowest || count == lowest + 1
    }

    @TLAName("Safety") @Temporal var safety: TemporalProperty {
        .always(!done || timesSwitched.values.allSatisfy { $0 > 0 })
    }

    @TLAName("Liveness") @Temporal var liveness: TemporalProperty { .eventually(done) }
}
