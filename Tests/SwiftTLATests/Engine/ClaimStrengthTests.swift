@testable import SwiftTLA
import Testing

/// Each claim below once passed a wrong answer. Each test hands the claim that wrong answer.
struct ClaimStrengthTests {
    @Test("a partition finer than the coarsest stable one fails stable")
    func linkedPartitionRejectsFinerPartition() throws {
        // 0 and 4 both lead to 2, so they belong together.
        let configuration = LinkedPartition.Configuration(observations: [0, 0, 0, 0, 0],
            offsets: [0, 1, 2, 3, 3, 4], labels: [0, 0, 0, 0], targets: [2, 3, 3, 2])
        var machine = try LinkedPartition.Machine.makeMachine(configuration: configuration)
        _ = try machine.runToCompletion(maximumSteps: configuration.stepBound)
        #expect(machine.state.blocks == [0, 1, 1, 3, 0])
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        var finest = machine.state
        finest.blocks = [0, 1, 2, 3, 4]
        let wrong = LinkedPartition.Machine._machineForRefinement(finest, configuration: configuration)
        #expect(try wrong.violatedInvariants(checking: [.stable], atLevel: 1) == [.stable])
    }

    @Test("an answer that lists a group twice fails answerCoversTheRequest")
    func tarjanSplitterRejectsDuplicateGroup() throws {
        let configuration = TarjanSplitter.Configuration(nodeCount: 2, offsets: [0, 0, 0], targets: [])
        let machine = try TarjanSplitter.Machine.makeMachine(configuration: configuration)
        var twice = machine.state
        twice.nodes = [1]
        twice.groups = [[1], [1]]
        let wrong = try TarjanSplitter.Machine._machineForRefinement(
            twice, carrying: machine.snapshot._swiftTLACarried, configuration: configuration)
        #expect(try wrong.violatedInvariants(atLevel: 1) == [.answerCoversTheRequest])
    }

    @Test("an arrival that needed the probe and finished without it fails requiredProbeRan")
    func claimInspectionRejectsSkippedProbe() throws {
        let machine = try ClaimInspection.Machine.makeMachine()
        var skipped = machine.state
        skipped.probe = true
        let wrong = try ClaimInspection.Machine._machineForRefinement(skipped, carrying: machine.snapshot._swiftTLACarried)
        #expect(try wrong.violatedInvariants(atLevel: 1) == [.requiredProbeRan])
    }
}
