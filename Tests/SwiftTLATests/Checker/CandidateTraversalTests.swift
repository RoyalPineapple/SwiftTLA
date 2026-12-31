import SwiftTLACompilerSupport
import Testing
import SwiftParser
import SwiftSyntax
import SwiftBasicFormat
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct CandidateTraversalTests {
    @Test("Generated choices finish each candidate before advancing the outer choice")
    func visitsCandidatesInOrder() throws {
        let machine = try OrderedCandidateChoices(configuredWith: .init())
        let successors = try machine.successors()
        // Candidates run in hash order (only CHOOSE and replay sort), so the claim is the nesting: each outer
        // candidate's inner choices all come out before the next outer candidate starts.
        let pairs = successors.map { $0.machine.first * 10 + $0.machine.second }
        #expect(pairs.sorted() == [11, 12, 22])
        let outer = successors.map(\.machine.first)
        #expect(zip(outer, outer.dropFirst()).filter { $0 != $1 }.count == 1, "\(pairs)")
        #expect(successors.allSatisfy { $0.machine.previous == 0 })
        #expect(machine.first == 0)
        var checking: [OrderedCandidateChoices] = []
        try machine.visitOutcomes(for: nil) { outcome in
            if case .step(let step) = outcome { checking.append(step.successor) }
            return true
        }
        #expect(Set(checking.map { $0.snapshot }) == Set(successors.map { $0.machine.snapshot }))
        #expect(checking.count == successors.count)
        let selected = try #require(successors.first { $0.machine.first == 2 }?.machine)
        #expect(try selected.successors().allSatisfy { $0.machine.previous == 2 })
    }
}
