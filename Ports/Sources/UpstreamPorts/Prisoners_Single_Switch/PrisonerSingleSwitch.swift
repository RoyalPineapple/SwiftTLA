// Prisoners use one shared switch to learn whether everyone has visited the room.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/Prisoners_Single_Switch/Prisoner.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/Prisoners_Single_Switch/Prisoner.tla.
@TLAModel
package struct PrisonerSingleSwitchModel {
    package enum Light: String, CaseIterable {
        case off, on
    }

    @TLAName("Prisoner") package let prisoners: Set<String>
    @TLAName("Light_Unknown") package let initialLightIsUnknown: Bool

    /// Upstream `Counter == CHOOSE p \in Prisoner : TRUE`.
    var designatedCounter: String { #choose(from: prisoners) { _ in true } }
    var otherPrisoners: Set<String> { prisoners.subtracting(Set<String>([designatedCounter])) }
    var signalLimit: Int { initialLightIsUnknown ? 2 : 1 }
    var victoryThreshold: Int { initialLightIsUnknown ? 2 * prisoners.count - 1 : prisoners.count }

    private(set) package var count: Int = 1
    private(set) package var announced: Bool = false
    private(set) package var signalled: [String: Int]
    private(set) package var light: Light
    @TLAName("has_visited") private(set) package var visitedPrisoners: Set<String> = Set<String>()

    init(prisoners: Set<String>, initialLightIsUnknown: Bool) {
        self.prisoners = prisoners
        self.initialLightIsUnknown = initialLightIsUnknown
        signalled = Dictionary(uniqueKeysWithValues: prisoners.subtracting(Set<String>([#choose(from: prisoners) { _ in true }]))
            .map { prisoner in (prisoner, 0) })
        light = #anyOf(initialLightIsUnknown ? Set<Light>([.off, .on]) : Set<Light>([.off]))
    }

    @Fair(.each) @TLAName("WardenAction") @Action
    mutating func visitSwitchRoom(@In(\Self.prisoners) prisoner: String) {
        if prisoner == designatedCounter {
            if light == .on {
                light = .off
                count = count + 1
            }
            announced = count >= victoryThreshold
        } else if light == .off && signalled[prisoner]! < signalLimit {
            light = .on
            signalled[prisoner] = signalled[prisoner]! + 1
        }
        visitedPrisoners.insert(prisoner)
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        (1...victoryThreshold + 1).contains(count)
            && Set<Bool>([false, true]).contains(announced)
            && Set(signalled.keys) == otherPrisoners && otherPrisoners.allSatisfy { prisoner in (0...2).contains(signalled[prisoner]!) }
            && Set<Light>([.off, .on]).contains(light)
            && visitedPrisoners.isSubset(of: prisoners)
    }

    @TLAName("VictoryOK") @Invariant var victoryOK: Bool { !announced || visitedPrisoners == prisoners }

    @TLAName("Terminating") @Temporal var terminating: TemporalProperty { .eventually(announced) }
}

package enum PrisonerSingleSwitchChecks {
    package typealias Run = PrisonerSingleSwitchModel.Machine.ValidationScenario

    private static let group: Set<String> = ["Alice", "Bob", "Eve"]
    package static let prisonerValidation = run("prisonerValidation", label: "Prisoner", prisoners: group, unknownLight: false)
    package static let prisonerLightUnknown = run("PrisonerLightUnknown", prisoners: group, unknownLight: true)
    package static let prisonerSolo = run("PrisonerSolo", prisoners: ["Alice"], unknownLight: false)
    package static let prisonerSoloLightUnknown = run("PrisonerSoloLightUnknown", prisoners: ["Alice"], unknownLight: true)

    private static func run(_ name: String, label: String? = nil, prisoners: Set<String>, unknownLight: Bool) -> Run {
        .run(name, label: label, configuration: .init(prisoners: prisoners, initialLightIsUnknown: unknownLight),
             checking: [.TypeOK, .VictoryOK, .Terminating])
    }

    package static let scenarios = [prisonerValidation, prisonerLightUnknown, prisonerSolo, prisonerSoloLightUnknown]
}
