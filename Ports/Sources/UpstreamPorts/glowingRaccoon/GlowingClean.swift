// The model counts molecules as a PCR cycle heats, cools, anneals, and extends them.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/glowingRaccoon/clean.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum GlowingCleanModel {
    package struct Configuration: Sendable {
        @TLAName("DNA") package let initialDNA: Int
        @TLAName("PRIMER") package let initialPrimer: Int
    }

    package enum Temperature: String, CaseIterable, Sendable {
        case warm = "Warm", hot = "Hot", tooHot = "TooHot"
    }

    package struct State {
        package var tee: Temperature = .hot
        package var primer: Int
        package var dna: Int
        package var template: Int = 0
        package var hybrid: Int = 0
    }

    package enum Action: String, CaseIterable, Sendable {
        case heat
        case cool
        case anneal
        case extend
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "clean") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.naturals)
            let state = State.initially(in: scope,
                primer: .value(config.initialPrimer),
                dna: .value(config.initialDNA))
            let total = state.template + state.primer + 2 * (state.dna + state.hybrid)

            Do(Action.heat, when: state.tee == Temperature.hot) {
                state.tee.set(Temperature.tooHot)
                state.primer += state.hybrid
                state.template.set(state.template + state.hybrid + 2 * state.dna)
                state.dna.set(0)
                state.hybrid.set(0)
            }
            Do(Action.cool, when: state.tee == Temperature.tooHot) { state.tee.set(Temperature.hot) }
            Do(Action.anneal, when: state.tee == Temperature.hot) {
                With(IntRange(1, through: If(state.primer < state.template, then: state.primer, else: state.template))) { k in
                    state.tee.set(Temperature.warm)
                    state.primer.set(state.primer - k)
                    state.template.set(state.template - k)
                    state.hybrid.set(state.hybrid + k)
                }
            }
            Do(Action.extend, when: state.tee == Temperature.warm) {
                state.tee.set(Temperature.hot)
                state.dna += state.hybrid
                state.hybrid.set(0)
            }

            Invariant("TypeOK") {
                Temperature.all.contains(state.tee)
                state.primer >= 0 && state.dna >= 0 && state.template >= 0 && state.hybrid >= 0
            }
            Invariant("primerPositive") { state.primer >= 0 }
            Invariant("preservationInvariant") { total == config.initialPrimer + 2 * config.initialDNA }
            Temporal("preservationProperty", .alwaysStep(on: total) { before, after in before == after })
        }
    }
}

package enum GlowingCleanChecks {
    package typealias Run = GlowingCleanModel.Machine.ValidationScenario

    package static let upstream = publishedChecks("Upstream", .init(initialDNA: 5, initialPrimer: 5))
    package static let upstreamSmallStock = publishedChecks("UpstreamSmallStock", .init(initialDNA: 1, initialPrimer: 2))

    private static func publishedChecks(_ name: String, _ stock: GlowingCleanModel.Configuration) -> Run {
        .run(name, configuration: stock, checking: [.TypeOK, .primerPositive, .preservationInvariant, .preservationProperty])
    }

    package static let aPclean = apChecks("APclean", .init(initialDNA: 5, initialPrimer: 5))
    package static let aPcleanSmallStock = apChecks("APcleanSmallStock", .init(initialDNA: 1, initialPrimer: 2))

    private static func apChecks(_ name: String, _ stock: GlowingCleanModel.Configuration) -> Run {
        .run(name, configuration: stock, checking: [.TypeOK, .primerPositive, .preservationInvariant])
    }

    package static let scenarios = [upstream, upstreamSmallStock, aPclean, aPcleanSmallStock]
}
