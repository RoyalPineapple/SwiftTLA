// The PCR product model tracks different strand lengths through each reaction.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/glowingRaccoon/product.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum GlowingProductModel {
    package struct Configuration: Sendable {
        @TLAName("DNA") package let initialDNA: Int
        @TLAName("PRIMER") package let initialPrimer: Int
    }

    package struct State {
        package var tee: FormalString = "Hot"
        package var primer: Int
        package var longTemplate: Int = 0
        package var shortTemplate: Int = 0
        package var tinyTemplate: Int = 0
        package var longHybrid: Int = 0
        package var shortHybrid: Int = 0
        package var tinyHybrid: Int = 0
        package var longLongDouble: Int
        package var shortLongDouble: Int = 0
        package var tinyShortDouble: Int = 0
        package var product: Int = 0
        package var stage: FormalString = "init"
        package var cycle: Int = 0
    }

    package enum Action: String, CaseIterable, Sendable {
        case heat
        case cool
        case anneal
        case extend
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "product") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.naturals)
            let state = State.initially(in: scope,
                primer: .value(config.initialPrimer),
                longLongDouble: .value(config.initialDNA))

            let templates: Expr<Int> = state.longTemplate.expr + state.shortTemplate.expr + state.tinyTemplate
            let hybrids: Expr<Int> = state.longHybrid.expr + state.shortHybrid.expr + state.tinyHybrid
            let doubles: Expr<Int> = state.longLongDouble.expr + state.shortLongDouble.expr + state.tinyShortDouble.expr + state.product

            let heat = Do(Action.heat, when: state.tee == "Hot" && (state.stage == "init" || state.stage == "extended")) {
                state.stage.set("denatured")
                state.tee.set("TooHot")
                let nextPrimer: Expr<Int> = state.primer + hybrids
                state.primer.set(nextPrimer)
                let nextLongTemplate: Expr<Int> = state.longTemplate.expr + state.longHybrid.expr + state.shortLongDouble.expr + 2 * state.longLongDouble.expr
                state.longTemplate.set(nextLongTemplate)
                let nextShortTemplate: Expr<Int> = state.shortTemplate.expr + state.shortHybrid.expr + state.shortLongDouble.expr + state.tinyShortDouble
                state.shortTemplate.set(nextShortTemplate)
                let nextTinyTemplate: Expr<Int> = state.tinyTemplate.expr + state.tinyHybrid.expr + state.tinyShortDouble.expr + 2 * state.product.expr
                state.tinyTemplate.set(nextTinyTemplate)
                state.longHybrid.set(0)
                state.shortHybrid.set(0)
                state.tinyHybrid.set(0)
                state.longLongDouble.set(0)
                state.shortLongDouble.set(0)
                state.tinyShortDouble.set(0)
                state.product.set(0)
            }
            let cool = Do(Action.cool, when: state.tee == "TooHot" && state.stage == "denatured") {
                state.tee.set("Hot")
                state.stage.set("ready")
            }
            let anneal = Do(Action.anneal, when: state.tee == "Hot" && state.stage == "ready") {
                With(IntRange(0, through: state.longTemplate), IntRange(0, through: state.shortTemplate),
                     IntRange(0, through: state.tinyTemplate)) { long, short, tiny in
                    let count: Expr<Int> = long + short + tiny
                    Guard(count >= 1 && count <= state.primer)
                    state.tee.set("Warm")
                    state.stage.set("annealed")
                    state.primer.set(state.primer - count)
                    state.longTemplate.set(state.longTemplate - long)
                    state.shortTemplate.set(state.shortTemplate - short)
                    state.tinyTemplate.set(state.tinyTemplate - tiny)
                    state.longHybrid.set(state.longHybrid.expr + long)
                    state.shortHybrid.set(state.shortHybrid.expr + short)
                    state.tinyHybrid.set(state.tinyHybrid.expr + tiny)
                }
            }
            let extend = Do(Action.extend, when: state.tee == "Warm" && state.stage == "annealed") {
                state.stage.set("extended")
                state.cycle += 1
                state.tee.set("Hot")
                state.shortLongDouble.set(state.shortLongDouble.expr + state.longHybrid)
                state.tinyShortDouble.set(state.tinyShortDouble.expr + state.shortHybrid)
                state.product.set(state.product.expr + state.tinyHybrid)
                state.longHybrid.set(0)
                state.shortHybrid.set(0)
                state.tinyHybrid.set(0)
            }

            WeakFairness(anneal)
            WeakFairness(heat)
            WeakFairness(cool)
            WeakFairness(extend)

            Invariant("TypeOK") {
                Set<FormalString>(["Warm", "Hot", "TooHot"]).contains(state.tee)
                state.primer >= 0 && state.cycle >= 0
                state.longTemplate >= 0 && state.shortTemplate >= 0 && state.tinyTemplate >= 0
                state.longHybrid >= 0 && state.shortHybrid >= 0 && state.tinyHybrid >= 0
                state.longLongDouble >= 0 && state.shortLongDouble >= 0 && state.tinyShortDouble >= 0 && state.product >= 0
                Set<FormalString>(["init", "ready", "annealed", "extended", "denatured"]).contains(state.stage)
            }
            Invariant("thirdCycleProduct") { state.cycle >= 3 || state.product == 0 }
            let stagesInstance = Instance(of: GlowingStagesModel.Machine.self) {
                Bind(\.initialDNA, to: config.initialDNA)
                Bind(\.initialPrimer, to: config.initialPrimer)
            }
            Refinement("stagesSpec", instance: stagesInstance) {
                Map(\.tee, projecting: state.tee)
                Map(\.primer, from: state.primer)
                Map(\.dna, from: doubles)
                Map(\.template, from: templates)
                Map(\.hybrid, from: hybrids)
                Map(\.stage, projecting: state.stage)
                Map(\.cycle, from: state.cycle)
            }
            Eventually("primerDepleted", state.primer == 0)
        }
    }
}

package enum GlowingProductChecks {
    package typealias Run = GlowingProductModel.Machine.ValidationScenario

    package static let upstream = publishedChecks("Upstream", .init(initialDNA: 5, initialPrimer: 5))
    package static let upstreamSmallStock = publishedChecks("UpstreamSmallStock", .init(initialDNA: 1, initialPrimer: 2))

    private static func publishedChecks(_ name: String, _ stock: GlowingProductModel.Configuration) -> Run {
        .run(name, configuration: stock, checking: [.TypeOK, .thirdCycleProduct, .primerDepleted, .stagesSpec], deadlock: nil)
    }

    package static let scenarios = [upstream, upstreamSmallStock]
}
