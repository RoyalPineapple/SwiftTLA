@testable import SwiftTLA
import Testing

/// Each claim below once passed a wrong answer. Each test hands the claim that wrong answer.
struct ClaimStrengthTests {
    @Test("a partition finer than the coarsest stable one fails stable")
    func linkedPartitionRejectsFinerPartition() throws {
        // 0 and 4 both lead to 2, so they belong together.
        let configuration = LinkedPartition.Configuration(observations: [0, 0, 0, 0, 0],
            offsets: [0, 1, 2, 3, 3, 4], labels: [0, 0, 0, 0], targets: [2, 3, 3, 2])
        var machine = try LinkedPartition(configuredWith: configuration)
        _ = try machine.runToCompletion(maximumSteps: configuration.stepBound)
        #expect(machine.blocks == [0, 1, 1, 3, 0])
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        let wrong = machine.replacing(blocks: [0, 1, 2, 3, 4])
        #expect(try wrong.violatedInvariants(checking: [.stable], atLevel: 1) == [.stable])
    }

    @Test("an answer that lists a group twice fails answerCoversTheRequest")
    func tarjanSplitterRejectsDuplicateGroup() throws {
        let machine = try TarjanSplitter(configuredWith: .init())
        let wrong = try machine.replacing(graph: StateGraph(count: 2, offsets: [0, 0, 0], targets: [], initial: []),
    nodes: [1], groups: [[1], [1]])
        #expect(try wrong.violatedInvariants(atLevel: 1) == [.answerCoversTheRequest])
    }

    @Test("an arrival that needed the probe and finished without it fails requiredProbeRan")
    func claimInspectionRejectsSkippedProbe() throws {
        let machine = try ClaimInspection(configuredWith: .init())
        let wrong = try machine.replacing(probe: true)
        #expect(try wrong.violatedInvariants(atLevel: 1) == [.requiredProbeRan])
    }
}

private extension LinkedPartition {
    func replacing(blocks blocksValue: [Int]? = nil) -> Self {
        Self(observations: observations, offsets: offsets, labels: labels, targets: targets,
            blocks: blocksValue ?? blocks, next: next, representatives: representatives, pc: pc)
    }
}

private extension TarjanSplitter {
    func replacing(graph graphValue: StateGraph? = nil, nodes nodesValue: Set<Int>? = nil,
        groups groupsValue: [Set<Int>]? = nil) throws -> Self {
        let altered = Self(graph: graphValue ?? graph, asked: asked, nodes: nodesValue ?? nodes, index: index,
            lowlink: lowlink, next: next, slot: slot, reached: reached, base: base, order: order, tried: tried,
            stack: stack, height: height, path: path, groups: groupsValue ?? groups)
        return try Self._machineForRefinement(altered, carrying: _swiftTLACarried)
    }
}

private extension ClaimInspection {
    func replacing(probe probeValue: Bool? = nil) throws -> Self {
        let altered = Self(phase: phase, probe: probeValue ?? probe, reached: reached, failed: failed,
            probeRan: probeRan)
        return try Self._machineForRefinement(altered, carrying: _swiftTLACarried)
    }
}
