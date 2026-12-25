@_spi(Checking) @testable import SwiftTLA
import Testing

struct WitnessSelectionModelTests {
    @Test("the streamed selector agrees with Swift's lexicographic first minimum at every prefix of random keys")
    func streamsFirstMinimum() throws {
        var generator = SeededGenerator(state: 0x5170_71)
        for _ in 0..<120 {
            let keys = (0..<Int.random(in: 0...12, using: &generator)).map { _ in
                (0..<Int.random(in: 1...8, using: &generator)).map { _ in Int.random(in: 0...3, using: &generator) }
            }
            var machine = try WitnessSelection.Machine.makeMachine(configuration: .init(keys: keys))
            var selected: [Int] = []
            for index in keys.indices {
                // The runtime uses this same helper without retaining every candidate.
                if WitnessSelection.prefers(keys[index], over: selected) { selected = keys[index] }
                try machine.send(.consider)
                let expected = try #require(keys.indices.prefix(index + 1).min { lhs, rhs in
                    keys[lhs].lexicographicallyPrecedes(keys[rhs])
                })
                #expect(machine.state.selected == expected + 1)
                #expect(selected == keys[expected])
            }
            try machine.send(.finish)
            #expect(machine.state.finished)
            #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        }
    }

    @Test("every selector claim is checked on empty, tied and adversarial lasso keys")
    func checksAllSelectorClaims() throws {
        // The ordering is prefix length, then cycle length, then states, then actions. The final candidate is tied.
        let keys = [[3, 1, 1, 1], [1, 2, 1, 1], [1, 1, 3, 1], [1, 1, 2, 3], [1, 1, 2, 1], [1, 1, 2, 1]]
        for candidates in [[], keys] {
            let report = try CheckRequest<WitnessSelection.Machine>("witness selection",
                configuration: .init(keys: candidates), checking: Set(WitnessSelection.Machine.Property.allCases))
                .checkReport(maximumStates: 100)
            guard case .exhausted(let reached) = report.outcome else {
                Issue.record("\(report.description)")
                continue
            }
            #expect(reached.temporalResults[.terminates]?.status == .satisfied)
        }
    }

    @Test("the selector claims reject a later equal key, nonminimum key and premature finish")
    func rejectsCorruptedSelection() throws {
        let config = WitnessSelection.Configuration(keys: [[3, 1], [2, 1], [2, 1]])
        var machine = try WitnessSelection.Machine.makeMachine(configuration: config)
        for _ in config.keys { try machine.send(.consider) }
        try machine.send(.finish)
        #expect(machine.state.selected == 2)
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)

        for selected in [1, 3] {
            var wrong = machine.state
            wrong.selected = selected
            let corrupted = WitnessSelection.Machine._machineForRefinement(wrong, configuration: config)
            #expect(try corrupted.violatedInvariants(checking: [.firstMinimumOfConsidered], atLevel: 1)
                == [.firstMinimumOfConsidered])
        }
        var unfinished = machine.state
        unfinished.considered = 2
        let premature = WitnessSelection.Machine._machineForRefinement(unfinished, configuration: config)
        #expect(try premature.violatedInvariants(checking: [.finishedConsidersEveryKey], atLevel: 1)
            == [.finishedConsidersEveryKey])
    }
}
