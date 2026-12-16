import Foundation
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing
import UpstreamParity

struct ReachedChoiceTests {
    @Test func qualifiedChoiceOnlyRunsAfterPrefix() throws {
        for (ready, choices, expected) in [(false, [], [2]), (true, [], []), (true, [false, true], [1, 2])] {
            let machine = try ReachedChoiceModel.Machine.makeMachine(.init(ready: ready, choices: choices, count: 0))
            let successors = try machine.successors(for: .step)
            #expect(successors.map(\.state.count).sorted() == expected)
            #expect(successors.allSatisfy { $0.state.ready == ready && $0.state.choices == choices })
        }
    }

    @Test func elseIfChoiceAndContinuationFollowTheReachedConditions() throws {
        func successors(preferred: Bool = false, divisor: Int = 1, first: [Bool] = [], second: [Bool] = []) throws -> [Int] {
            let machine = try ChainedChoiceModel.Machine.makeMachine(
                .init(preferred: preferred, divisor: divisor, first: first, second: second, count: 0))
            return try machine.successors(for: .step).map(\.state.count).sorted()
        }

        #expect(try successors(preferred: true, divisor: 0) == [11])
        #expect(throws: NativeMachineEvaluationError.divisionByZero) { try successors(divisor: 0) }
        #expect(try successors(divisor: -1) == [31])
        #expect(try successors() == [])
        #expect(try successors(first: [false, true]) == [31])
        #expect(try successors(first: [true], second: [false, true]) == [21, 31])
    }

    @Test func multipleChoicesRetainOnlyTheAuthoredBranchOccurrences() throws {
        typealias Machine = ChainedChoiceModel.Machine
        let machine = try Machine.makeMachine(
            .init(preferred: false, divisor: 1, first: [false, true], second: [false, true], count: 0))
        var context = CheckingContext(registers: try machine.initialCheckingRegisters())
        context.startRecordingBranchYields()
        let successors = try machine.successors(for: .step, checking: &context)
        let yields = context.finishRecordingBranchYields()

        // One else occurrence comes from the first false choice. The second choice
        // is reached only from the first true choice, and contributes two more.
        #expect(successors.map(\.state.count).sorted() == [21, 31])
        #expect(yields.count == 3)
        #expect(yields.filter(\.retained).count == 2)
        let arms = try yields.map { yield in
            let key = try #require(yield.arm)
            return try #require(Machine.authoredBranchLocations[key])
        }
        let locations = Machine.authoredBranchLocations.values.sorted { $0.line < $1.line }
        try #require(locations.count == 2)
        #expect(arms.filter { $0 == locations[0] }.count == 1)
        #expect(arms.filter { $0 == locations[1] }.count == 2)
    }

    @Test(.enabled(if: pinnedTLCIsInstalled))
    func exportedChoiceBypassesAnEmptyDomainWhenThePrefixFails() throws {
        let scenario = ReachedChoiceModel.Machine.ValidationScenario.run("ReachedChoice", checking: [], deadlock: nil)
        let rendered = try CompiledModel(contentsOf: testSourceFile("ReachedChoiceFixtures.swift"),
                                         declarationNamed: "ReachedChoiceModel").render(validation: scenario)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (report, _) = try expectCompleteConfiguredTLCMatch(scenario: scenario, caseID: "reached-choice",
            rendered: rendered, maximumStates: 2, in: directory)
        #expect(report.initialStates == 1)
        #expect(report.states == 2)
        #expect(report.edges == 1)
        print("Semantic probe · reached-choice · starts=\(report.initialStates) states=\(report.states) edges=\(report.edges)")
    }
}
