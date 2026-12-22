// The model counts molecules as a PCR cycle heats, cools, anneals, and extends them.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/glowingRaccoon/clean.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct GlowingCleanModel {
    package enum Tee: String, CaseIterable, Hashable, Sendable {
        case warm = "Warm"
        case hot = "Hot"
        case tooHot = "TooHot"
    }

    @TLAName("DNA") package let initialDNA: Int
    @TLAName("PRIMER") package let initialPrimer: Int

    private(set) package var tee: Tee = .hot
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
        try #when(tee == .hot)
        tee = .tooHot
        primer += hybrid
        template += hybrid + 2 * dna
        dna = 0
        hybrid = 0
    }

    @Action mutating func cool() throws {
        try #when(tee == .tooHot)
        tee = .hot
    }

    @Action mutating func anneal() throws {
        try #when(tee == .hot)
        // `1..natMin(primer, template)` is empty in TLA+ when the minimum is 0; a Swift range would stop the process there.
        let limit = primer < template ? primer : template
        try #when(limit >= 1)
        let k = try #oneOf(1...limit)
        tee = .warm
        primer -= k
        template -= k
        hybrid += k
    }

    @Action mutating func extend() throws {
        try #when(tee == .warm)
        tee = .hot
        dna += hybrid
        hybrid = 0
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        primer >= 0 && dna >= 0 && template >= 0 && hybrid >= 0
    }

    @Invariant var primerPositive: Bool { primer >= 0 }

    @Invariant var preservationInvariant: Bool { total == initialPrimer + 2 * initialDNA }

    @Temporal var preservationProperty: TemporalProperty {
        .alwaysStep(on: total) { before, after in before == after }
    }
}
