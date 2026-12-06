// This version adds the current stage and cycle to the PCR reaction model.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/glowingRaccoon/stages.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum GlowingStagesModel {
    package struct State {
        package var tee: FormalString
        package var primer: Int
        package var dna: Int
        package var template: Int = 0
        package var hybrid: Int = 0
        package var stage: FormalString
        package var cycle: Int = 0
    }

    package enum Action: String, CaseIterable, Sendable {
        case heat
        case cool
        case anneal
        case extend
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "stages") { (scope: SpecificationScope) in
            Extends(.naturals)
            let DNA = scope.parameter(as: Int.self, in: 5...5)
            let PRIMER = scope.parameter(as: Int.self, in: 5...5)
            let state = State.initially(in: scope,
                tee: .value("Hot"),
                primer: .value(PRIMER),
                dna: .value(DNA),
                stage: .value("init"))

            let heat = Do(Action.heat, when: state.tee == "Hot" && (state.stage == "init" || state.stage == "extended")) {
                state.stage.set("denatured")
                state.tee.set("TooHot")
                state.primer.set(state.primer + state.hybrid)
                state.template.set(state.template + state.hybrid + 2 * state.dna)
                state.dna.set(0)
                state.hybrid.set(0)
            }
            let cool = Do(Action.cool, when: state.tee == "TooHot" && state.stage == "denatured") {
                state.tee.set("Hot")
                state.stage.set("ready")
            }
            let anneal = Do(Action.anneal, when: state.tee == "Hot" && state.stage == "ready") {
                With(IntRange(1, through: If(state.primer < state.template, then: state.primer, else: state.template))) { k in
                    state.tee.set("Warm")
                    state.stage.set("annealed")
                    state.primer.set(state.primer - k)
                    state.template.set(state.template - k)
                    state.hybrid.set(state.hybrid + k)
                }
            }
            let extend = Do(Action.extend, when: state.tee == "Warm" && state.stage == "annealed") {
                state.stage.set("extended")
                state.cycle += 1
                state.tee.set("Hot")
                state.dna.set(state.dna + state.hybrid)
                state.hybrid.set(0)
            }

            WeakFairness(anneal)
            WeakFairness(heat)
            WeakFairness(cool)
            WeakFairness(extend)

            Invariant("TypeOK") {
                Set<FormalString>(["Warm", "Hot", "TooHot"]).contains(state.tee)
                state.primer >= 0 && state.dna >= 0 && state.template >= 0 && state.hybrid >= 0 && state.cycle >= 0
                Set<FormalString>(["init", "ready", "annealed", "extended", "denatured"]).contains(state.stage)
            }
            let cleanInstance = Instance(of: GlowingCleanModel.Machine.self) {
                Bind(\.DNA, to: DNA)
                Bind(\.PRIMER, to: PRIMER)
            }
            Refinement("cleanSpec", instance: cleanInstance) {
                Map(\.tee, projecting: state.tee)
                Map(\.primer, from: state.primer)
                Map(\.dna, from: state.dna)
                Map(\.template, from: state.template)
                Map(\.hybrid, from: state.hybrid)
            }
            Eventually("primerDepleted", state.primer == 0)
        }
    }
}

package enum GlowingStagesChecks {
    package typealias Run = GlowingStagesModel.Machine.ValidationScenario

    package static var upstream: Run {
        get throws {
            try .run("Upstream",
                     configuration: .init(DNA: 5, PRIMER: 5),
                     checking: [.TypeOK, .primerDepleted, .cleanSpec],
                     deadlock: nil)
        }
    }

    package static var aPstages: Run {
        get throws {
            try .run("APstages",
                     configuration: .init(DNA: 5, PRIMER: 5),
                     checking: [.TypeOK],
                     deadlock: nil)
        }
    }

    package static var scenarios: [Run] { get throws { try [upstream, aPstages] } }
}
