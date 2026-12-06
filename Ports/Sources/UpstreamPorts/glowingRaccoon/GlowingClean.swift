// The model counts molecules as a PCR cycle heats, cools, anneals, and extends them.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/glowingRaccoon/clean.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum GlowingCleanModel {
    private enum Step: String, CaseIterable { case heat, cool, anneal, extend }

    package static var spec: TLASpec {
        #spec("clean") { scope in
            Extends(.naturals)
            let DNA = scope.parameter(as: Int.self, in: 5...5)
            let PRIMER = scope.parameter(as: Int.self, in: 5...5)
            let tee = scope.sharedVar(initial: "Hot")
            let primer = scope.sharedVar(initial: PRIMER)
            let dna = scope.sharedVar(initial: DNA)
            let template = scope.sharedVar(initial: 0)
            let hybrid = scope.sharedVar(initial: 0)
            let total = template + primer + 2 * (dna + hybrid)

            Do(Step.heat, when: tee == "Hot") {
                tee.set("TooHot")
                primer.set(primer + hybrid)
                template.set(template + hybrid + 2 * dna)
                dna.set(0)
                hybrid.set(0)
            }
            Do(Step.cool, when: tee == "TooHot") { tee.set("Hot") }
            Do(Step.anneal, when: tee == "Hot") {
                With(IntRange(1, through: If(primer < template, then: primer, else: template))) { k in
                    tee.set("Warm")
                    primer.set(primer - k)
                    template.set(template - k)
                    hybrid.set(hybrid + k)
                }
            }
            Do(Step.extend, when: tee == "Warm") {
                tee.set("Hot")
                dna.set(dna + hybrid)
                hybrid.set(0)
            }

            Invariant("TypeOK") {
                Set<String>(["Warm", "Hot", "TooHot"]).contains(tee)
                primer >= 0 && dna >= 0 && template >= 0 && hybrid >= 0
            }
            Invariant("primerPositive") { primer >= 0 }
            Invariant("preservationInvariant") { total == PRIMER + 2 * DNA }
            Temporal("preservationProperty", .alwaysStep(on: total) { before, after in before == after })
        }
    }
}

package enum GlowingCleanChecks {
    package typealias Run = GlowingCleanModel.Machine.ValidationScenario

    package static var upstream: Run {
        get throws {
            try .run("Upstream",
                     configuration: .init(DNA: 5, PRIMER: 5),
                     checking: [.TypeOK, .primerPositive, .preservationInvariant, .preservationProperty])
        }
    }

    package static var aPclean: Run {
        get throws {
            try .run("APclean",
                     configuration: .init(DNA: 5, PRIMER: 5),
                     checking: [.TypeOK, .primerPositive, .preservationInvariant])
        }
    }

    package static var scenarios: [Run] { get throws { try [upstream, aPclean] } }
}
