// The PCR product model tracks different strand lengths through each reaction.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/glowingRaccoon/product.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("product") @TLAModel
package struct GlowingProductModel {
    package enum Tee: String, CaseIterable, Hashable, Sendable {
        case warm = "Warm"
        case hot = "Hot"
        case tooHot = "TooHot"
    }

    package enum Stage: String, CaseIterable, Hashable, Sendable {
        case initial = "init"
        case ready
        case annealed
        case extended
        case denatured
    }

    @TLAName("DNA") package let initialDNA: Int
    @TLAName("PRIMER") package let initialPrimer: Int

    private(set) package var tee: Tee = .hot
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
    private(set) package var stage: Stage = .initial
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

    @Fair @Action mutating func heat() throws {
        try #when(tee == .hot && (stage == .initial || stage == .extended))
        stage = .denatured
        tee = .tooHot
        primer += hybrids
        longTemplate += longHybrid + shortLongDouble + 2 * longLongDouble
        shortTemplate += shortHybrid + shortLongDouble + tinyShortDouble
        tinyTemplate += tinyHybrid + tinyShortDouble + 2 * product
        longHybrid = 0
        shortHybrid = 0
        tinyHybrid = 0
        longLongDouble = 0
        shortLongDouble = 0
        tinyShortDouble = 0
        product = 0
    }

    @Fair @Action mutating func cool() throws {
        try #when(tee == .tooHot && stage == .denatured)
        tee = .hot
        stage = .ready
    }

    @Fair @Action mutating func anneal() throws {
        try #when(tee == .hot && stage == .ready)
        let long = try #oneOf(0...longTemplate)
        let short = try #oneOf(0...shortTemplate)
        let tiny = try #oneOf(0...tinyTemplate)
        let count = long + short + tiny
        try #when(count >= 1 && count <= primer)
        tee = .warm
        stage = .annealed
        primer -= count
        longTemplate -= long
        shortTemplate -= short
        tinyTemplate -= tiny
        longHybrid += long
        shortHybrid += short
        tinyHybrid += tiny
    }

    @Fair @Action mutating func extend() throws {
        try #when(tee == .warm && stage == .annealed)
        stage = .extended
        cycle += 1
        tee = .hot
        shortLongDouble += longHybrid
        tinyShortDouble += shortHybrid
        product += tinyHybrid
        longHybrid = 0
        shortHybrid = 0
        tinyHybrid = 0
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        primer >= 0 && cycle >= 0
            && longTemplate >= 0 && shortTemplate >= 0 && tinyTemplate >= 0
            && longHybrid >= 0 && shortHybrid >= 0 && tinyHybrid >= 0
            && longLongDouble >= 0 && shortLongDouble >= 0 && tinyShortDouble >= 0 && product >= 0
    }

    @Invariant var thirdCycleProduct: Bool { cycle >= 3 || product == 0 }

    @TLAName("stagesSpec") @Refinement var stages: GlowingStagesModel {
        GlowingStagesModel(
            initialDNA: initialDNA, initialPrimer: initialPrimer, tee: SwiftTLA.formalProjection(tee), primer: primer, dna: doubles,
            template: templates, hybrid: hybrids, stage: SwiftTLA.formalProjection(stage), cycle: cycle
        )
    }

    @Temporal var primerDepleted: TemporalProperty { .eventually(primer == 0) }
}
