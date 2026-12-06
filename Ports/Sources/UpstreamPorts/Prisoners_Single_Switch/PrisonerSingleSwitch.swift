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
        #spec(State.self, actions: Action.self, named: "Prisoner") { (scope: SpecificationScope) in
            Extends(.finiteSets, .naturals)
            let prisoners = scope.parameter(tlaName: "Prisoner", as: Set<FormalString>.self,
                in: Set<Set<FormalString>>([Set(["Alice"]), Set(["Alice", "Bob", "Eve"])]))
            let initialLightIsUnknown = scope.parameter(tlaName: "Light_Unknown", as: Bool.self)
            let designatedCounter = Select(from: prisoners) { _ in true }
            let otherPrisoners = prisoners.removing(designatedCounter)
            let signalLimit = If(initialLightIsUnknown, then: 2, else: 1)
            let victoryThreshold = If(initialLightIsUnknown,
                then: 2 * prisoners.count - 1, else: prisoners.count)

            let state = State.initially(in: scope,
                signalled: .value(Dictionary<FormalString, Int>.mapping(over: otherPrisoners) { _ in 0 }),
                light: .oneOf(If(initialLightIsUnknown,
                then: SetExpr<Light>.literal(.off, .on),
                else: SetExpr<Light>.literal(.off))))

            let visitSwitchRoom = Do(Action.Label.visitSwitchRoom, over: prisoners) { prisoner in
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
                    && state.visitedPrisoners.isSubset(of: prisoners)
            }
            Invariant("VictoryOK") { !state.announced || state.visitedPrisoners == prisoners }
            Eventually("Terminating", state.announced)
        }
    }
}

package enum PrisonerSingleSwitchChecks {
    package typealias Run = PrisonerSingleSwitchModel.Machine.ValidationScenario

    package static var prisonerValidation: Run {
        get throws {
            try .run("prisonerValidation",
                     label: "Prisoner",
                     configuration: .init(prisoners: ["Alice", "Bob", "Eve"], initialLightIsUnknown: false),
                     checking: [.TypeOK, .VictoryOK, .Terminating])
        }
    }

    package static var prisonerLightUnknown: Run {
        get throws {
            try .run("PrisonerLightUnknown",
                     configuration: .init(prisoners: ["Alice", "Bob", "Eve"], initialLightIsUnknown: true),
                     checking: [.TypeOK, .VictoryOK, .Terminating])
        }
    }

    package static var prisonerSolo: Run {
        get throws {
            try .run("PrisonerSolo",
                     configuration: .init(prisoners: ["Alice"], initialLightIsUnknown: false),
                     checking: [.TypeOK, .VictoryOK, .Terminating])
        }
    }

    package static var prisonerSoloLightUnknown: Run {
        get throws {
            try .run("PrisonerSoloLightUnknown",
                     configuration: .init(prisoners: ["Alice"], initialLightIsUnknown: true),
                     checking: [.TypeOK, .VictoryOK, .Terminating])
        }
    }

    package static var scenarios: [Run] { get throws { try [prisonerValidation, prisonerLightUnknown, prisonerSolo, prisonerSoloLightUnknown] } }
}
