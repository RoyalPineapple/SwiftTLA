// This version adds the current stage and cycle to the PCR reaction model.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/glowingRaccoon/stages.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("stages") @TLAModel
package struct GlowingStagesModel {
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
    private(set) package var dna: Int
    private(set) package var template = 0
    private(set) package var hybrid = 0
    private(set) package var stage: Stage = .initial
    private(set) package var cycle = 0

    init(initialDNA: Int, initialPrimer: Int) {
        self.initialDNA = initialDNA
        self.initialPrimer = initialPrimer
        primer = initialPrimer
        dna = initialDNA
    }

    @Fair @Action mutating func heat() throws {
        try #when(tee == .hot && (stage == .initial || stage == .extended))
        stage = .denatured
        tee = .tooHot
        primer += hybrid
        template += hybrid + 2 * dna
        dna = 0
        hybrid = 0
    }

    @Fair @Action mutating func cool() throws {
        try #when(tee == .tooHot && stage == .denatured)
        tee = .hot
        stage = .ready
    }

    @Fair @Action mutating func anneal() throws {
        try #when(tee == .hot && stage == .ready)
        // `1..natMin(primer, template)` is empty in TLA+ when the minimum is 0; a Swift range would stop the process there.
        let limit = primer < template ? primer : template
        try #when(limit >= 1)
        let count = try #oneOf(1...limit)
        tee = .warm
        stage = .annealed
        primer -= count
        template -= count
        hybrid += count
    }

    @Fair @Action mutating func extend() throws {
        try #when(tee == .warm && stage == .annealed)
        stage = .extended
        cycle += 1
        tee = .hot
        dna += hybrid
        hybrid = 0
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        primer >= 0 && dna >= 0 && template >= 0 && hybrid >= 0 && cycle >= 0
    }

    @TLAName("cleanSpec") @Refinement var clean: GlowingCleanModel {
        GlowingCleanModel(
            initialDNA: initialDNA, initialPrimer: initialPrimer, tee: SwiftTLA.formalProjection(tee), primer: primer, dna: dna, template: template,
            hybrid: hybrid
        )
    }

    @Temporal var primerDepleted: TemporalProperty { .eventually(primer == 0) }
}
