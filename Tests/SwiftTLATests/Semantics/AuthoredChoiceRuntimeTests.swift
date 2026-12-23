import Testing
@testable import SwiftTLA

/// The runtime under the model words: one run of a step per combination of `#oneOf` choices.
@Suite("Authored choice runtime")
struct AuthoredChoiceRuntimeTests {
    @Test("a step runs once for each combination of choices, and a refused run leaves no state")
    func everyCombinationRunsOnce() throws {
        var reached: [[Int]] = []
        try _forEachAuthoredSuccessor(of: [Int](), { picked in
            let member = try _oneOf(Set([1, 2, 3]))
            let offset = try _oneOf([10, 20])
            try _when(member != 2, "member is 2")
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

}
