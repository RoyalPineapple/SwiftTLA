// This version adds the current stage and cycle to the PCR reaction model.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/glowingRaccoon/stages.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("stages") @TLAModel
package struct GlowingStagesModel {
    @TLAName("DNA") package let initialDNA: Int
    @TLAName("PRIMER") package let initialPrimer: Int

    private(set) package var tee: String = "Hot"
    private(set) package var primer: Int
    private(set) package var dna: Int
    private(set) package var template = 0
    private(set) package var hybrid = 0
    private(set) package var stage: String = "init"
    private(set) package var cycle = 0

    init(initialDNA: Int, initialPrimer: Int) {
        self.initialDNA = initialDNA
        self.initialPrimer = initialPrimer
        primer = initialPrimer
        dna = initialDNA
    }

    @Fair @Action mutating func heat() throws {
        try #when(tee == "Hot" && (stage == "init" || stage == "extended"))
        stage = "denatured"
        tee = "TooHot"
        primer += hybrid
        template = template + hybrid + 2 * dna
        dna = 0
        hybrid = 0
    }

    @Fair @Action mutating func cool() throws {
        try #when(tee == "TooHot" && stage == "denatured")
        tee = "Hot"
        stage = "ready"
    }

    @Fair @Action mutating func anneal() throws {
        try #when(tee == "Hot" && stage == "ready")
        // `1..natMin(primer, template)` is empty in TLA+ when the minimum is 0; a Swift range would stop the process there.
        let limit = primer < template ? primer : template
        try #when(limit >= 1)
        let count = try #oneOf(1...limit)
        tee = "Warm"
        stage = "annealed"
        primer = primer - count
        template = template - count
        hybrid += count
    }

    @Fair @Action mutating func extend() throws {
        try #when(tee == "Warm" && stage == "annealed")
        stage = "extended"
        cycle += 1
        tee = "Hot"
        dna += hybrid
        hybrid = 0
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(["Warm", "Hot", "TooHot"]).contains(tee)
            && primer >= 0 && dna >= 0 && template >= 0 && hybrid >= 0 && cycle >= 0
            && Set(["init", "ready", "annealed", "extended", "denatured"]).contains(stage)
    }

    @TLAName("cleanSpec") @Refinement var clean: (configuration: GlowingCleanModel.Configuration, state: GlowingCleanModel.State) {
        (configuration: .init(initialDNA: initialDNA, initialPrimer: initialPrimer),
         state: .init(tee: tee, primer: primer, dna: dna, template: template, hybrid: hybrid))
    }

    @Temporal var primerDepleted: TemporalProperty { .eventually(primer == 0) }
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
