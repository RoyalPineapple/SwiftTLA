// This version adds the current stage and cycle to the PCR reaction model.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/glowingRaccoon/stages.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum GlowingStagesModel {
    package struct Configuration: Sendable {
        @TLAName("DNA") package let initialDNA: Int
        @TLAName("PRIMER") package let initialPrimer: Int
    }

    package enum Stage: String, CaseIterable, Sendable {
        case initial = "init", ready, annealed, extended, denatured
    }

    package typealias Temperature = GlowingCleanModel.Temperature

    package struct State {
        package var tee: Temperature = .hot
        package var primer: Int
        package var dna: Int
        package var template: Int = 0
        package var hybrid: Int = 0
        package var stage: Stage = .initial
        package var cycle: Int = 0
    }

    package enum Action: String, CaseIterable, Sendable {
        case heat
        case cool
        case anneal
        case extend
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "stages") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.naturals)
            let state = State.initially(in: scope,
                primer: .value(config.initialPrimer),
                dna: .value(config.initialDNA))

            let heat = Do(Action.heat, when: state.tee == Temperature.hot && (state.stage == Stage.initial || state.stage == Stage.extended)) {
                state.stage.set(Stage.denatured)
                state.tee.set(Temperature.tooHot)
                state.primer += state.hybrid
                state.template.set(state.template + state.hybrid + 2 * state.dna)
                state.dna.set(0)
                state.hybrid.set(0)
            }
            let cool = Do(Action.cool, when: state.tee == Temperature.tooHot && state.stage == Stage.denatured) {
                state.tee.set(Temperature.hot)
                state.stage.set(Stage.ready)
            }
            let anneal = Do(Action.anneal, when: state.tee == Temperature.hot && state.stage == Stage.ready) {
                With(IntRange(1, through: If(state.primer < state.template, then: state.primer, else: state.template))) { k in
                    state.tee.set(Temperature.warm)
                    state.stage.set(Stage.annealed)
                    state.primer.set(state.primer - k)
                    state.template.set(state.template - k)
                    state.hybrid.set(state.hybrid + k)
                }
            }
            let extend = Do(Action.extend, when: state.tee == Temperature.warm && state.stage == Stage.annealed) {
                state.stage.set(Stage.extended)
                state.cycle += 1
                state.tee.set(Temperature.hot)
                state.dna += state.hybrid
                state.hybrid.set(0)
            }

            WeakFairness(anneal)
            WeakFairness(heat)
            WeakFairness(cool)
            WeakFairness(extend)

            Invariant("TypeOK") {
                Temperature.all.contains(state.tee)
                state.primer >= 0 && state.dna >= 0 && state.template >= 0 && state.hybrid >= 0 && state.cycle >= 0
                Stage.all.contains(state.stage)
            }
            let cleanInstance = Instance(of: GlowingCleanModel.Machine.self) {
                Bind(\.initialDNA, to: config.initialDNA)
                Bind(\.initialPrimer, to: config.initialPrimer)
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

    package static let upstream = publishedChecks("Upstream", .init(initialDNA: 5, initialPrimer: 5))
    package static let upstreamSmallStock = publishedChecks("UpstreamSmallStock", .init(initialDNA: 1, initialPrimer: 2))

    private static func publishedChecks(_ name: String, _ stock: GlowingStagesModel.Configuration) -> Run {
        .run(name, configuration: stock, checking: [.TypeOK, .primerDepleted, .cleanSpec], deadlock: nil)
    }

    package static let aPstages = apChecks("APstages", .init(initialDNA: 5, initialPrimer: 5))
    package static let aPstagesSmallStock = apChecks("APstagesSmallStock", .init(initialDNA: 1, initialPrimer: 2))

    private static func apChecks(_ name: String, _ stock: GlowingStagesModel.Configuration) -> Run {
        .run(name, configuration: stock, checking: [.TypeOK], deadlock: nil)
    }

    package static let scenarios = [upstream, upstreamSmallStock, aPstages, aPstagesSmallStock]
}
