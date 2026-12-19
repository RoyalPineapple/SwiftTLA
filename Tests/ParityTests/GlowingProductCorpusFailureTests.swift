import SwiftTLA
import Testing
import UpstreamPorts

struct GlowingProductCorpusFailureTests {
    #if os(macOS) || os(Linux)
    /// Annealing adds the chosen strands to the hybrid counts, which already stand near `Int.max`. The author's
    /// `+=` overflows, which stops the process: the check catches the stop in a child process.
    @Test("Annealing past Int.max stops the process")
    func annealingOverflow() async {
        await #expect(processExitsWith: .failure) {
            let state = GlowingProductModel.Machine.State(tee: "Hot", primer: 2, longTemplate: 1,
                shortTemplate: 2, tinyTemplate: 0, longHybrid: Int.max, shortHybrid: Int.max - 1,
                tinyHybrid: 0, longLongDouble: 0, shortLongDouble: 0, tinyShortDouble: 0,
                product: 0, stage: "ready", cycle: 0)
            var machine = GlowingProductModel.Machine._machineForRefinement(state,
                configuration: .init(initialDNA: 5, initialPrimer: 5))
            // A thrown error returns normally, so only a stop of the process fails the child.
            _ = try? machine.send(.anneal)
        }
    }
    #endif
}
