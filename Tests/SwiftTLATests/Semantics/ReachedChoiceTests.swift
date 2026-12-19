import Foundation
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing
import UpstreamParity

struct ReachedChoiceTests {
    @Test func qualifiedChoiceOnlyRunsAfterPrefix() throws {
        for (ready, choices, expected) in [(false, [], [2]), (true, [], []), (true, [false, true], [1, 2])] {
            var machine = try ReachedChoiceModel.Machine.makeMachine(configuration: .init(allowsPreparation: ready))
            if ready { try machine.send(.prepare(populated: !choices.isEmpty)) }
            try #require(machine.state.ready == ready && machine.state.choices == choices)
            let successors = try machine.successors(for: .step)
            #expect(successors.map(\.state.count).sorted() == expected)
            #expect(successors.allSatisfy { $0.state.ready == ready && $0.state.choices == choices })
        }
    }

    @Test func elseIfChoiceAndContinuationFollowTheReachedConditions() throws {
        func successors(preferred: Bool = false, divisor: Int = 1, first: [Bool] = [], second: [Bool] = []) throws -> [Int] {
            let machine = try preparedChain(preferred: preferred, divisor: divisor, first: first, second: second)
            return try machine.successors(for: .step).map(\.state.count).sorted()
        }

        #expect(try successors(preferred: true, divisor: 0) == [11])
        #expect(try successors(divisor: -1) == [31])
        #expect(try successors() == [])
        #expect(try successors(first: [false, true]) == [31])
        #expect(try successors(first: [true], second: [false, true]) == [21, 31])
    }

    @Test func multipleChoicesRetainOnlyTheAuthoredBranchOccurrences() throws {
        typealias Machine = ChainedChoiceModel.Machine
        let machine = try preparedChain(first: [false, true], second: [false, true])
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
        let scenario = ReachedChoiceModel.Machine.ValidationScenario.run(
            "ReachedChoice", configuration: .init(allowsPreparation: false), checking: [], deadlock: nil)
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

    private func preparedChain(
        preferred: Bool = false, divisor: Int = 1, first: [Bool], second: [Bool]
    ) throws -> ChainedChoiceModel.Machine {
        var machine = try ChainedChoiceModel.Machine.makeMachine()
        try machine.send(.prepare(prefer: preferred, input: divisor, firstSize: first.count, populateSecond: !second.isEmpty))
        let state = machine.state
        try #require(state.preferred == preferred && state.divisor == divisor && state.first == first && state.second == second)
        return machine
    }
}

// With a divisor of zero the else-if condition divides by zero: the author's method stops the program, as it does in
// the app. Each check runs in a child process. A thrown error returns normally, so only a stop of the process fails the
// child.
#if os(macOS) || os(Linux)
extension ReachedChoiceTests {
    @Test func elseIfConditionThatDividesByZeroStops() async {
        await #expect(processExitsWith: .failure) {
            var machine = try? ChainedChoiceModel.Machine.makeMachine()
            _ = try? machine?.send(.prepare(prefer: false, input: 0, firstSize: 0, populateSecond: false))
            _ = try? machine?.successors(for: .step)
        }
    }
}
#endif
