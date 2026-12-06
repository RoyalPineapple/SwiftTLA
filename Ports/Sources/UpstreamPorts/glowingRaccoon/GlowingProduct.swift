// The PCR product model tracks different strand lengths through each reaction.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/glowingRaccoon/product.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum GlowingProductModel {
    private enum Step: String, CaseIterable { case heat, cool, anneal, extend }

    package static var spec: TLASpec {
        #spec("product") { scope in
            Extends(.naturals)
            let DNA = scope.parameter(as: Int.self, in: 5...5)
            let PRIMER = scope.parameter(as: Int.self, in: 5...5)
            let tee = scope.sharedVar(initial: "Hot")
            let primer = scope.sharedVar(initial: PRIMER)
            let longTemplate = scope.sharedVar(initial: 0)
            let shortTemplate = scope.sharedVar(initial: 0)
            let tinyTemplate = scope.sharedVar(initial: 0)
            let longHybrid = scope.sharedVar(initial: 0)
            let shortHybrid = scope.sharedVar(initial: 0)
            let tinyHybrid = scope.sharedVar(initial: 0)
            let longLongDouble = scope.sharedVar(initial: DNA)
            let shortLongDouble = scope.sharedVar(initial: 0)
            let tinyShortDouble = scope.sharedVar(initial: 0)
            let product = scope.sharedVar(initial: 0)
            let stage = scope.sharedVar(initial: "init")
            let cycle = scope.sharedVar(initial: 0)

            let templates: Expr<Int> = longTemplate.expr + shortTemplate.expr + tinyTemplate
            let hybrids: Expr<Int> = longHybrid.expr + shortHybrid.expr + tinyHybrid
            let doubles: Expr<Int> = longLongDouble.expr + shortLongDouble.expr + tinyShortDouble.expr + product

            let heat = Do(Step.heat, when: tee == "Hot" && (stage == "init" || stage == "extended")) {
                stage.set("denatured")
                tee.set("TooHot")
                let nextPrimer: Expr<Int> = primer + hybrids
                primer.set(nextPrimer)
                let nextLongTemplate: Expr<Int> = longTemplate.expr + longHybrid.expr + shortLongDouble.expr + 2 * longLongDouble.expr
                longTemplate.set(nextLongTemplate)
                let nextShortTemplate: Expr<Int> = shortTemplate.expr + shortHybrid.expr + shortLongDouble.expr + tinyShortDouble
                shortTemplate.set(nextShortTemplate)
                let nextTinyTemplate: Expr<Int> = tinyTemplate.expr + tinyHybrid.expr + tinyShortDouble.expr + 2 * product.expr
                tinyTemplate.set(nextTinyTemplate)
                longHybrid.set(0)
                shortHybrid.set(0)
                tinyHybrid.set(0)
                longLongDouble.set(0)
                shortLongDouble.set(0)
                tinyShortDouble.set(0)
                product.set(0)
            }
            let cool = Do(Step.cool, when: tee == "TooHot" && stage == "denatured") {
                tee.set("Hot")
                stage.set("ready")
            }
            let anneal = Do(Step.anneal, when: tee == "Hot" && stage == "ready") {
                With(IntRange(0, through: longTemplate), IntRange(0, through: shortTemplate),
                     IntRange(0, through: tinyTemplate)) { long, short, tiny in
                    let count: Expr<Int> = long + short + tiny
                    Guard(count >= 1 && count <= primer)
                    tee.set("Warm")
                    stage.set("annealed")
                    primer.set(primer - count)
                    longTemplate.set(longTemplate - long)
                    shortTemplate.set(shortTemplate - short)
                    tinyTemplate.set(tinyTemplate - tiny)
                    longHybrid.set(longHybrid.expr + long)
                    shortHybrid.set(shortHybrid.expr + short)
                    tinyHybrid.set(tinyHybrid.expr + tiny)
                }
            }
            let extend = Do(Step.extend, when: tee == "Warm" && stage == "annealed") {
                stage.set("extended")
                cycle += 1
                tee.set("Hot")
                shortLongDouble.set(shortLongDouble.expr + longHybrid)
                tinyShortDouble.set(tinyShortDouble.expr + shortHybrid)
                product.set(product.expr + tinyHybrid)
                longHybrid.set(0)
                shortHybrid.set(0)
                tinyHybrid.set(0)
            }

            WeakFairness(anneal)
            WeakFairness(heat)
            WeakFairness(cool)
            WeakFairness(extend)

            Invariant("TypeOK") {
                Set<String>(["Warm", "Hot", "TooHot"]).contains(tee)
                primer >= 0 && cycle >= 0
                longTemplate >= 0 && shortTemplate >= 0 && tinyTemplate >= 0
                longHybrid >= 0 && shortHybrid >= 0 && tinyHybrid >= 0
                longLongDouble >= 0 && shortLongDouble >= 0 && tinyShortDouble >= 0 && product >= 0
                Set<String>(["init", "ready", "annealed", "extended", "denatured"]).contains(stage)
            }
            Invariant("thirdCycleProduct") { cycle >= 3 || product == 0 }
            let stagesInstance = Instance(of: GlowingStagesModel.Machine.self) {
                Bind(\.DNA, to: DNA)
                Bind(\.PRIMER, to: PRIMER)
            }
            Refinement("stagesSpec", instance: stagesInstance) {
                Map(\.tee, projecting: tee)
                Map(\.primer, from: primer)
                Map(\.dna, from: doubles)
                Map(\.template, from: templates)
                Map(\.hybrid, from: hybrids)
                Map(\.stage, projecting: stage)
                Map(\.cycle, from: cycle)
            }
            Eventually("primerDepleted", primer == 0)
        }
    }
}

package enum GlowingProductChecks {
    package typealias Run = GlowingProductModel.Machine.ValidationScenario

    package static var upstream: Run {
        get throws {
            try .run("Upstream",
                     configuration: .init(DNA: 5, PRIMER: 5),
                     checking: [.TypeOK, .thirdCycleProduct, .primerDepleted, .stagesSpec],
                     deadlock: nil)
        }
    }

    package static var scenarios: [Run] { get throws { try [upstream] } }
}
