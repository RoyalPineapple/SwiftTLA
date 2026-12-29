import SwiftTLA
import ModelRunSupport
import Testing
import UpstreamPorts

struct GlowingProductCorpusFailureTests {
    #if os(macOS) || os(Linux)
    /// Annealing adds the chosen strands to the hybrid counts, which already stand at `Int.max`. The author's
    /// `+=` overflows, which stops the process: the check catches the stop in a child process. `send` picks one
    /// `#oneOf` value at random, so every enabled choice (at least one long or short strand) must overflow.
    @Test("Annealing past Int.max stops the process")
    func annealingOverflow() async {
        expectTrap(.overflow, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let state = GlowingProductModel.Machine.State(tee: .hot, primer: 2, longTemplate: 1,
                shortTemplate: 2, tinyTemplate: 0, longHybrid: Int.max, shortHybrid: Int.max,
                tinyHybrid: 0, longLongDouble: 0, shortLongDouble: 0, tinyShortDouble: 0,
                product: 0, stage: .ready, cycle: 0)
            var machine = GlowingProductModel.Machine._machineForRefinement(state,
                configuration: .init(initialDNA: 5, initialPrimer: 5))
            guard machine.state.longHybrid == .max, machine.state.shortHybrid == .max else { return }
            try atTrap { try machine.send(.anneal) }
        })
    }
    #endif
}
