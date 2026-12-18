// The PCR product model tracks different strand lengths through each reaction.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/glowingRaccoon/product.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "product")
package struct GlowingProductModel {
    @TLAName("DNA") package let initialDNA: Int
    @TLAName("PRIMER") package let initialPrimer: Int

    private(set) package var tee: String = "Hot"
    private(set) package var primer: Int
    private(set) package var longTemplate = 0
    private(set) package var shortTemplate = 0
    private(set) package var tinyTemplate = 0
    private(set) package var longHybrid = 0
    private(set) package var shortHybrid = 0
    private(set) package var tinyHybrid = 0
    private(set) package var longLongDouble: Int
    private(set) package var shortLongDouble = 0
    private(set) package var tinyShortDouble = 0
    private(set) package var product = 0
    private(set) package var stage: String = "init"
    private(set) package var cycle = 0

    init(initialDNA: Int, initialPrimer: Int) {
        self.initialDNA = initialDNA
        self.initialPrimer = initialPrimer
        primer = initialPrimer
        longLongDouble = initialDNA
    }

    var templates: Int { longTemplate + shortTemplate + tinyTemplate }
    var hybrids: Int { longHybrid + shortHybrid + tinyHybrid }
    var doubles: Int { longLongDouble + shortLongDouble + tinyShortDouble + product }

    @Fair @Action("heat") mutating func heat() throws {
        try require(tee == "Hot" && (stage == "init" || stage == "extended"))
        stage = "denatured"
        tee = "TooHot"
        primer += hybrids
        longTemplate = longTemplate + longHybrid + shortLongDouble + 2 * longLongDouble
        shortTemplate = shortTemplate + shortHybrid + shortLongDouble + tinyShortDouble
        tinyTemplate = tinyTemplate + tinyHybrid + tinyShortDouble + 2 * product
        longHybrid = 0
        shortHybrid = 0
        tinyHybrid = 0
        longLongDouble = 0
        shortLongDouble = 0
        tinyShortDouble = 0
        product = 0
    }

    @Fair @Action("cool") mutating func cool() throws {
        try require(tee == "TooHot" && stage == "denatured")
        tee = "Hot"
        stage = "ready"
    }

    @Fair @Action("anneal") mutating func anneal() throws {
        try require(tee == "Hot" && stage == "ready")
        let long = try oneOf(0...longTemplate)
        let short = try oneOf(0...shortTemplate)
        let tiny = try oneOf(0...tinyTemplate)
        let count = long + short + tiny
        try require(count >= 1 && count <= primer)
        tee = "Warm"
        stage = "annealed"
        primer = primer - count
        longTemplate = longTemplate - long
        shortTemplate = shortTemplate - short
        tinyTemplate = tinyTemplate - tiny
        longHybrid += long
        shortHybrid += short
        tinyHybrid += tiny
    }

    @Fair @Action("extend") mutating func extend() throws {
        try require(tee == "Warm" && stage == "annealed")
        stage = "extended"
        cycle += 1
        tee = "Hot"
        shortLongDouble += longHybrid
        tinyShortDouble += shortHybrid
        product += tinyHybrid
        longHybrid = 0
        shortHybrid = 0
        tinyHybrid = 0
    }

    @Invariant("TypeOK") var typeOK: Bool {
        Set(["Warm", "Hot", "TooHot"]).contains(tee)
            && primer >= 0 && cycle >= 0
            && longTemplate >= 0 && shortTemplate >= 0 && tinyTemplate >= 0
            && longHybrid >= 0 && shortHybrid >= 0 && tinyHybrid >= 0
            && longLongDouble >= 0 && shortLongDouble >= 0 && tinyShortDouble >= 0 && product >= 0
            && Set(["init", "ready", "annealed", "extended", "denatured"]).contains(stage)
    }

    @Invariant("thirdCycleProduct") var thirdCycleProduct: Bool { cycle >= 3 || product == 0 }

    @Refinement("stagesSpec") var stages: (configuration: GlowingStagesModel.Configuration, state: GlowingStagesModel.State) {
        (configuration: .init(initialDNA: initialDNA, initialPrimer: initialPrimer),
         state: .init(tee: tee, primer: primer, dna: doubles, template: templates, hybrid: hybrids, stage: stage, cycle: cycle))
    }

    @Temporal("primerDepleted") var primerDepleted: TemporalProperty { .eventually(primer == 0) }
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
