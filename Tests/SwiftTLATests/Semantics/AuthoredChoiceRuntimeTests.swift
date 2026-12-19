import Testing
@testable import SwiftTLA

/// The runtime under the model words: one run of a step per combination of `#oneOf` choices, and the process control
/// that learns which turn follows a turn's result.
@Suite("Authored choice runtime")
struct AuthoredChoiceRuntimeTests {
    @Test("a step runs once for each combination of choices, and a refused run leaves no state")
    func everyCombinationRunsOnce() throws {
        var reached: [[Int]] = []
        try _forEachAuthoredSuccessor(of: [Int](), { picked in
            let member = try _oneOf(Set([1, 2, 3]))
            let offset = try _oneOf([10, 20])
            try _when(member != 2)
            picked = [member, offset]
        }, { reached.append($0) })
        #expect(reached.count == 4)
        #expect(Set(reached) == [[1, 10], [1, 20], [3, 10], [3, 20]])
    }

    @Test("a choice among no values refuses the step")
    func emptyChoiceRefuses() throws {
        var count = 0
        try _forEachAuthoredSuccessor(of: 0, { value in value = try _oneOf(Set<Int>()) }, { _ in count += 1 })
        #expect(count == 0)
    }

    @Test("the process control follows each result of a turn to the turn it leads to")
    func processControlFollowsResults() throws {
        let control = _AuthoredProcessControl(turns: [.boolean, .nothing])
        let process: @Sendable () async throws -> Void = {
            if try await _awaitedTurn(0, returning: Bool.self) {
                try await _awaitedTurn(1, returning: Void.self)
            }
        }
        #expect(try control.next(after: 0, result: true, running: process) == 1)
        #expect(try control.next(after: 0, result: false, running: process) == _AuthoredProcessControl.finished)
        #expect(try control.next(after: 1, running: process) == _AuthoredProcessControl.finished)
    }
}
