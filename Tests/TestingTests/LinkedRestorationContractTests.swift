@testable import CheckFixtures
@testable import SwiftTLA
import Testing

struct LinkedRestorationContractTests {
    @Test func generatedLeafAndCompositeHaveCompiledSwiftIdentities() throws {
        let leaf = try #require(FiniteChime.Machine._compiledSwiftDigest)
        let composite = try #require(CountRelay.Machine._compiledSwiftDigest)
        for digest in [leaf, composite] {
            #expect(digest.utf8.count == 64)
            #expect(digest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) || (65...70).contains($0) })
        }
        #expect(leaf != composite)
    }

    @Test func restoringAReachedChimePreservesBothBranchesWithoutReplayingItsOutput() throws {
        let start = try FiniteChime.Machine.makeMachine()
        let steps = try start.inputBindings(for: .ring)
        try #require(steps.count == 2)
        #expect(Set(steps.map(\.member.state.debug)) == [0, 1])

        for step in steps {
            #expect(step.member.state.count == 1)
            try requireCounted(step.requests, value: 1)
            let cleared = try step.member._systemStep()
            #expect(cleared.requests.isEmpty)
            #expect(cleared.member.snapshot == step.member.snapshot)

            let projection = try step.member.formalProjection(of: step.member.snapshot)
            let restoredMachine = try start._restoringReductionState(projection)
            let restored = try #require(restoredMachine)
            #expect(restored.snapshot == step.member.snapshot)
            let restoredProjection = try restored.formalProjection(of: restored.snapshot)
            #expect(restoredProjection == projection)
            let restoredEffects = try restored._systemStep()
            #expect(restoredEffects.requests.isEmpty)

            let next = try restored.inputBindings(for: .ring)
            try #require(next.count == 2)
            #expect(Set(next.map(\.member.state.debug)) == [0, 1])
            for successor in next {
                #expect(successor.member.state.count == 2)
                try requireCounted(successor.requests, value: 2)
                let blocked = try successor.member.inputBindings(for: .ring)
                #expect(blocked.isEmpty)
            }
        }
        #expect(start.state.count == 0)
        #expect(start.state.debug == 0)
    }

    private func requireCounted(_ requests: [TransitionEffectObservation], value: Int) throws {
        try #require(requests.count == 1)
        let output = try #require(requests.first)
        #expect(output.baseName == "counted")
        let typed = try output.value(as: FiniteChime.Output.self)
        #expect(typed == .counted(value: value))
        let fields = try output.arguments.map { try $0.formalValue }
        #expect(fields == [.int(value)])
    }
}
