// Prisoners use one shared switch to learn whether everyone has visited the room.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/Prisoners_Single_Switch/Prisoner.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/Prisoners_Single_Switch/Prisoner.tla.
@TLAModel
package enum PrisonerSingleSwitchModel {
    package enum Light: String, CaseIterable, FiniteTLAValueDomain {
        case off, on

        package static var defaultValue: Self { .off }
        package static let finiteValues = allCases
    }

    package struct Configuration {
        @TLAName("Prisoner") package let prisoners: Set<FormalString>
        @TLAName("Light_Unknown") package let initialLightIsUnknown: Bool
    }

    package struct State {
        package var count: Int = 1
        package var announced: Bool = false
        package var signalled: [FormalString: Int]
        package var light: Light
        @TLAName("has_visited") package var visitedPrisoners: Set<FormalString> = Set<FormalString>()
    }

    package enum Action: Hashable, Sendable {
        @TLAName("WardenAction") case visitSwitchRoom(prisoner: FormalString)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "Prisoner") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.finiteSets, .naturals)
            let designatedCounter = Select(from: config.prisoners) { _ in true }
            let otherPrisoners = config.prisoners.removing(designatedCounter)
            let signalLimit = If(config.initialLightIsUnknown, then: 2, else: 1)
            let victoryThreshold = If(config.initialLightIsUnknown,
                then: 2 * config.prisoners.count - 1, else: config.prisoners.count)

            let state = State.initially(in: scope,
                signalled: .value(Dictionary<FormalString, Int>.mapping(over: otherPrisoners) { _ in 0 }),
                light: .oneOf(If(config.initialLightIsUnknown,
                then: SetExpr<Light>.literal(.off, .on),
                else: SetExpr<Light>.literal(.off))))

            let visitSwitchRoom = Do(Action.Label.visitSwitchRoom, over: config.prisoners) { prisoner in
                If(prisoner == designatedCounter) {
                    If(state.light == Light.on) {
                        state.light.set(Light.off)
                        state.count += 1
                    }
                    state.announced.set(state.count >= victoryThreshold)
                }.ElseIf(state.light == Light.off && state.signalled[prisoner] < signalLimit) {
                    state.light.set(Light.on)
                    state.signalled[prisoner] += 1
                }
                state.visitedPrisoners.insert(prisoner)
            }
            WeakFairness(each: visitSwitchRoom)

            Invariant("TypeOK") {
                IntRange(1, through: victoryThreshold + 1).contains(state.count)
                    && Bool.all.contains(state.announced)
                    && Functions(from: otherPrisoners, to: IntRange(0, through: 2)).contains(state.signalled)
                    && SetExpr<Light>.literal(.off, .on).contains(state.light)
                    && state.visitedPrisoners.isSubset(of: config.prisoners)
            }
            Invariant("VictoryOK") { !state.announced || state.visitedPrisoners == config.prisoners }
            Eventually("Terminating", state.announced)
        }
    }
}

package enum PrisonerSingleSwitchChecks {
    package typealias Run = PrisonerSingleSwitchModel.Machine.ValidationScenario

    private static let group: Set<FormalString> = ["Alice", "Bob", "Eve"]
    package static let prisonerValidation = run("prisonerValidation", label: "Prisoner", prisoners: group, unknownLight: false)
    package static let prisonerLightUnknown = run("PrisonerLightUnknown", prisoners: group, unknownLight: true)
    package static let prisonerSolo = run("PrisonerSolo", prisoners: ["Alice"], unknownLight: false)
    package static let prisonerSoloLightUnknown = run("PrisonerSoloLightUnknown", prisoners: ["Alice"], unknownLight: true)

    private static func run(_ name: String, label: String? = nil, prisoners: Set<FormalString>, unknownLight: Bool) -> Run {
        .run(name, label: label, configuration: .init(prisoners: prisoners, initialLightIsUnknown: unknownLight),
             checking: [.TypeOK, .VictoryOK, .Terminating])
    }

    package static let scenarios = [prisonerValidation, prisonerLightUnknown, prisonerSolo, prisonerSoloLightUnknown]
}
