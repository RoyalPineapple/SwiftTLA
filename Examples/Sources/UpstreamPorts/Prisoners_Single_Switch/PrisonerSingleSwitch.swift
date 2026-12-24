// Prisoners use one shared switch to learn whether everyone has visited the room.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/Prisoners_Single_Switch/Prisoner.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct PrisonerSingleSwitchModel {
    package enum Light: String, CaseIterable {
        case off, on
    }
    /// The published prisoners, spelled as upstream's strings.
    package enum Prisoner: String, CaseIterable, Sendable {
        case alice = "Alice", bob = "Bob", eve = "Eve"
    }

    @TLAName("Prisoner") package let prisoners: Set<Prisoner>
    @TLAName("Light_Unknown") package let initialLightIsUnknown: Bool

    @TLAName("DesignatedCounter") static func designatedCounter(_ prisoners: Set<Prisoner>) -> Prisoner {
        #choose(from: prisoners) { _ in true }
    }
    @TLAName("NormalPrisoner") static func normalPrisoners(_ prisoners: Set<Prisoner>) -> Set<Prisoner> {
        prisoners.subtracting([designatedCounter(prisoners)])
    }
    /// How many times each other prisoner turns the light on: twice when the starting light is unknown,
    /// because the counter cannot tell whether the first light it sees was on from the start.
    @TLAName("SignalLimit") var signalLimit: Int { initialLightIsUnknown ? 2 : 1 }
    /// The count at which the counter knows everyone has visited.
    @TLAName("VictoryThreshold") var victoryThreshold: Int {
        initialLightIsUnknown ? prisoners.count * 2 - 1 : prisoners.count
    }

    private(set) package var count = 1
    private(set) package var announced = false
    private(set) package var signalled: TotalMap<Prisoner, Int>
    private(set) package var light: Light
    @TLAName("has_visited") private(set) package var visitedPrisoners: Set<Prisoner> = []

    init(prisoners: Set<Prisoner>, initialLightIsUnknown: Bool) {
        self.prisoners = prisoners
        self.initialLightIsUnknown = initialLightIsUnknown
        signalled = TotalMap(keys: Self.normalPrisoners(prisoners), repeating: 0)
        light = #anyOf(initialLightIsUnknown ? Set<Light>([.off, .on]) : Set<Light>([.off]))
    }

    @Fair(.each) @TLAName("WardenAction") @Action
    mutating func visitSwitchRoom(@In(\Self.prisoners) prisoner: Prisoner) {
        if prisoner == Self.designatedCounter(prisoners) {
            if light == .on {
                light = .off
                count += 1
            }
            announced = count >= victoryThreshold
        } else if light == .off && signalled[prisoner] < signalLimit {
            light = .on
            signalled[prisoner] += 1
        }
        visitedPrisoners.insert(prisoner)
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        (1...victoryThreshold + 1).contains(count)
            && Set(signalled.keys) == Self.normalPrisoners(prisoners)
            && signalled.values.allSatisfy { (0...2).contains($0) }
            && visitedPrisoners.isSubset(of: prisoners)
    }

    @TLAName("VictoryOK") @Invariant var victoryOK: Bool { !announced || visitedPrisoners == prisoners }

    @TLAName("Terminating") @Temporal var terminating: TemporalProperty { .eventually(announced) }
}
