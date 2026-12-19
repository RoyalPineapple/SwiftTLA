// The model counts molecules as a PCR cycle heats, cools, anneals, and extends them.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/glowingRaccoon/clean.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct GlowingCleanModel {
    @TLAName("DNA") package let initialDNA: Int
    @TLAName("PRIMER") package let initialPrimer: Int

    private(set) package var tee: String = "Hot"
    private(set) package var primer: Int
    private(set) package var dna: Int
    private(set) package var template: Int = 0
    private(set) package var hybrid: Int = 0

    init(initialDNA: Int, initialPrimer: Int) {
        self.initialDNA = initialDNA
        self.initialPrimer = initialPrimer
        primer = initialPrimer
        dna = initialDNA
    }

    var total: Int { template + primer + 2 * (dna + hybrid) }

    @Action mutating func heat() throws {
        try #when(tee == "Hot")
        tee = "TooHot"
        primer = primer + hybrid
        template = template + hybrid + 2 * dna
        dna = 0
        hybrid = 0
    }

    @Action mutating func cool() throws {
        try #when(tee == "TooHot")
        tee = "Hot"
    }

    @Action mutating func anneal() throws {
        try #when(tee == "Hot")
        // `1..natMin(primer, template)` is empty in TLA+ when the minimum is 0; a Swift range would stop the process there.
        let limit = primer < template ? primer : template
        try #when(limit >= 1)
        let k = try #oneOf(1...limit)
        tee = "Warm"
        primer = primer - k
        template = template - k
        hybrid = hybrid + k
    }

    @Action mutating func extend() throws {
        try #when(tee == "Warm")
        tee = "Hot"
        dna = dna + hybrid
        hybrid = 0
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set<String>(["Warm", "Hot", "TooHot"]).contains(tee)
            && primer >= 0 && dna >= 0 && template >= 0 && hybrid >= 0
    }

    @Invariant var primerPositive: Bool { primer >= 0 }

    @Invariant var preservationInvariant: Bool { total == initialPrimer + 2 * initialDNA }

    @Temporal var preservationProperty: TemporalProperty {
        .alwaysStep(on: total) { before, after in before == after }
    }
}

package enum GlowingCleanChecks {
    package typealias Run = GlowingCleanModel.Machine.ValidationScenario

    package static let upstream = publishedChecks("Upstream", .init(initialDNA: 5, initialPrimer: 5))
    package static let upstreamSmallStock = publishedChecks("UpstreamSmallStock", .init(initialDNA: 1, initialPrimer: 2))

    private static func publishedChecks(_ name: String, _ stock: GlowingCleanModel.Machine.Configuration) -> Run {
        .run(name, configuration: stock, checking: [.TypeOK, .primerPositive, .preservationInvariant, .preservationProperty])
    }

    package static let aPclean = apChecks("APclean", .init(initialDNA: 5, initialPrimer: 5))
    package static let aPcleanSmallStock = apChecks("APcleanSmallStock", .init(initialDNA: 1, initialPrimer: 2))

    private static func apChecks(_ name: String, _ stock: GlowingCleanModel.Machine.Configuration) -> Run {
        .run(name, configuration: stock, checking: [.TypeOK, .primerPositive, .preservationInvariant])
    }

    package static let scenarios = [upstream, upstreamSmallStock, aPclean, aPcleanSmallStock]
}
