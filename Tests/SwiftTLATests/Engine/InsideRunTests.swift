@testable import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing
import UpstreamParity

struct InsideRunTests {
    private struct Input: Sendable {
        let id: String
        let offsets: [Int]
        let targets: [Int]
        let keeping: [Bool]
        let limit: Int
        var leavesScope = false
        let answer: SwiftTLA.InsideRun.Decision
        var steps: Int?
        var from: Int?
    }

    /// The first state can finish after a later state with the same length. The filtered slots
    /// include a self-loop, an input closing a cycle and a parallel transition to the same target.
    private static let cases: [Input] = [
        .init(id: "empty", offsets: [0], targets: [], keeping: [], limit: 0,
              answer: .longest, steps: 0, from: 0),
        .init(id: "idle", offsets: [0, 0, 0], targets: [], keeping: [], limit: 0,
              answer: .longest, steps: 0, from: 1),
        .init(id: "self", offsets: [0, 1], targets: [1], keeping: [true], limit: 0, answer: .cycle),
        .init(id: "input", offsets: [0, 1], targets: [1], keeping: [false], limit: 0,
              answer: .longest, steps: 0, from: 1),
        .init(id: "parallel", offsets: [0, 2, 3, 4], targets: [2, 2, 3, 1],
              keeping: [false, true, true, false], limit: 2, answer: .longest, steps: 2, from: 1),
        .init(id: "parallel-first", offsets: [0, 2, 3, 4], targets: [2, 2, 3, 1],
              keeping: [true, false, true, false], limit: 1, answer: .pastGuard, steps: 2, from: 1),
        .init(id: "both-omitted", offsets: [0, 2, 3, 4], targets: [2, 2, 3, 1],
              keeping: [false, false, true, false], limit: 1, answer: .longest, steps: 1, from: 2),
        .init(id: "cycle", offsets: [0, 2, 3, 4], targets: [2, 2, 3, 1],
              keeping: [true, true, true, true], limit: 9, answer: .cycle),
        .init(id: "later-cycle", offsets: [0, 1, 1, 2], targets: [2, 3], keeping: [true, true],
              limit: 0, answer: .cycle),
        .init(id: "earliest", offsets: [0, 2, 3, 4, 4], targets: [3, 2, 4, 4],
              keeping: [true, true, true, true], limit: 1, answer: .pastGuard, steps: 2, from: 1),
        .init(id: "separate-roots", offsets: [0, 0, 1, 2, 3], targets: [1, 4, 1],
              keeping: [true, true, true], limit: 1, answer: .pastGuard, steps: 2, from: 3),
        .init(id: "guard-with-escape", offsets: [0, 1, 2, 2], targets: [2, 3], keeping: [true, true],
              limit: 1, leavesScope: true, answer: .noBound, steps: 2, from: 1),
        .init(id: "cycle-with-escape", offsets: [0, 1], targets: [1], keeping: [true],
              limit: 0, leavesScope: true, answer: .cycle)
    ]

    @Test("The generated engine keeps the physical inside moves and the earliest maximum", arguments: cases.indices)
    func production(index: Int) throws {
        let input = Self.cases[index]
        let answer = try SwiftTLA.InsideRun.run(.init(count: input.offsets.count - 1, offsets: input.offsets,
            targets: input.targets, keeping: input.keeping, limit: input.limit, leavesScope: input.leavesScope))
        #expect(answer.decision == input.answer, "\(input.id)")
        if let steps = input.steps { #expect(answer.steps == steps, "\(input.id)") }
        if let from = input.from { #expect(answer.origin == from, "\(input.id)") }
    }

    @Test("The literal bound decisions follow the configured native and pinned TLC graphs",
          .enabled(if: pinnedTLCIsInstalled), arguments: cases.indices)
    func parity(index: Int) throws {
        typealias Machine = SwiftTLAEngineModels.InsideRun
        let input = Self.cases[index]
        let configuration = Machine.Configuration(count: input.offsets.count - 1, offsets: input.offsets,
            targets: input.targets, keeping: input.keeping, limit: input.limit, leavesScope: input.leavesScope)
        let request = CheckRequest<Machine>("inside-run", configuration: configuration,
                                            checking: Set(Machine.Property.allCases), deadlock: nil)
        let result = try compareEngineWithTLC(request, declaration: "InsideRun", id: "inside-run-\(input.id)",
                                              importing: ["EngineGraphs", "TemporalClaims"])
        #expect(result.graphComplete)
        #expect(result.initialStates == 1)
        #expect(result.properties["terminates"] == .satisfied)
    }
}
