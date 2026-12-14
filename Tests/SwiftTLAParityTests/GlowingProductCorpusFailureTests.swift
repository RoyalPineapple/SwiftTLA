import Foundation
@testable import SwiftTLA
import SwiftTLACompilerSupport
import Testing
import UpstreamPorts

struct GlowingProductCorpusFailureTests {
    @Test("Annealing reports the first failing choice and commits none of its preceding writes")
    func orderedAnnealingFailure() throws {
        let state = GlowingProductModel.Machine.State(tee: "Hot", primer: 2, longTemplate: 1,
            shortTemplate: 2, tinyTemplate: 0, longHybrid: Int.max, shortHybrid: Int.max - 1,
            tinyHybrid: 0, longLongDouble: 0, shortLongDouble: 0, tinyShortDouble: 0,
            product: 0, stage: "ready", cycle: 0)
        var machine = GlowingProductModel.Machine._machineForRefinement(state,
            configuration: .init(initialDNA: 5, initialPrimer: 5))
        // (0, 2, 0) fails before (1, 0, 0), whose addition has different operands.
        #expect(throws: NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max - 1, 2])) {
            try machine.send(.anneal)
        }
        #expect(machine.state == state)
    }
}
