import Foundation
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

/// Runs the committed machine the trace parser runs to its end. Vertices numbered from zero; returns the
/// partner of each left vertex, or nil when the run fails.
private func generatedMatching(_ candidates: [[Int]], rightCount: Int) throws -> [Int]? {
    var machine = try BipartiteMatching.Machine.makeMachine(
        configuration: .init(candidates: candidates.map { $0.map { $0 + 1 } }, rightCount: rightCount))
    let bound = machine.configuration.stepBound
    let steps = try machine.runToCompletion(maximumSteps: bound)
    #expect(steps < bound, "\(candidates)")
    #expect(try machine.enabledActions() == [.Terminating])
    return machine.state.failed ? nil : machine.state.partner.map { $0 - 1 }
}

/// What a checked run found: nil when it exhausted the graph with no violation and the run always ends.
private func violation(_ candidates: [[Int]], rightCount: Int) throws -> String? {
    let report = try BipartiteMatching.Machine.ValidationScenario.run(
        "matching", configuration: .init(candidates: candidates, rightCount: rightCount),
        checking: Set(BipartiteMatching.Machine.Property.allCases)).checkReport(maximumStates: 4_096)
    guard case .exhausted(let reached) = report.outcome else { return report.description }
    return reached.temporalResults[.terminates]?.status == .satisfied ? nil : "the run does not always end"
}

/// A matching found is an injection along candidate edges that gives every left vertex a partner.
private func isMatching(_ partner: [Int], of candidates: [[Int]]) -> Bool {
    partner.count == candidates.count && Set(partner).count == partner.count
        && zip(partner, candidates).allSatisfy { $1.contains($0) }
}

/// The generated matching the trace parser runs is the one the hand-written augmenting-path search
/// found, it exists exactly when some assignment matches every left vertex, and the model keeps its
/// invariants on every small graph.
struct BipartiteMatchingModelTests {
    @Test("a run matches as the hand-written search did, and fails exactly when no assignment exists, on every graph of up to four by four",
          arguments: 0...4)
    func agreesOnEverySmallGraph(leftCount: Int) throws {
        for rightCount in 0...4 {
            for graph in BipartiteGraphs.all(leftCount: leftCount, rightCount: rightCount) {
                let partner = try generatedMatching(graph, rightCount: rightCount)
                #expect((partner != nil) == bruteForceMatchingExists(candidates: graph, rightCount: rightCount), "\(graph)")
                let owners = handWrittenMatching(candidates: graph)
                #expect(partner.map { Dictionary(uniqueKeysWithValues: $0.enumerated().map { ($1, $0) }) } == owners,
                        "\(graph)")
                if let partner { #expect(isMatching(partner, of: graph), "\(graph)") }
            }
        }
    }

    @Test("a run moves an earlier partner along an augmenting path, reads candidates in order and stops at the first unmatched vertex")
    func followsAugmentingPaths() throws {
        // Greedy takes 0 for the first vertex; the second can only have 0, so the first moves to 1.
        #expect(try generatedMatching([[0, 1], [0]], rightCount: 2) == [1, 0])
        // A path of length three: 2 takes 0 from 1, which takes 1 from 0, which takes 2.
        #expect(try generatedMatching([[1, 2], [0, 1], [0]], rightCount: 3) == [2, 1, 0])
        // Candidates in the other order give the other matching.
        #expect(try generatedMatching([[1, 0], [0, 1]], rightCount: 2) == [1, 0])
        #expect(try generatedMatching([[0, 1], [1, 0]], rightCount: 2) == [0, 1])
        // Repeated candidates, and no vertices at all.
        #expect(try generatedMatching([[1, 1], [0, 0, 1]], rightCount: 2) == [1, 0])
        #expect(try generatedMatching([], rightCount: 0) == [])
        // Two vertices want only 0; three vertices share two right vertices; a vertex with no candidates.
        #expect(try generatedMatching([[0], [0]], rightCount: 2) == nil)
        #expect(try generatedMatching([[0, 1], [0, 1], [1, 0]], rightCount: 2) == nil)
        #expect(try generatedMatching([[0], []], rightCount: 2) == nil)
    }

    @Test("a run agrees with the hand-written search on seeded graphs of up to forty vertices")
    func agreesOnRandomGraphs() throws {
        var generator = SeededGenerator(state: 0xB1A2_7173)
        for _ in 0..<300 {
            let count = Int.random(in: 1...40, using: &generator)
            let graph = (0..<count).map { _ in
                (0..<Int.random(in: 0...3, using: &generator)).map { _ in Int.random(in: 0..<count, using: &generator) }
            }
            let partner = try generatedMatching(graph, rightCount: count)
            #expect(partner.map { Dictionary(uniqueKeysWithValues: $0.enumerated().map { ($1, $0) }) }
                == handWrittenMatching(candidates: graph), "\(graph)")
            if let partner { #expect(isMatching(partner, of: graph), "\(graph)") }
        }
        // A deep search: vertex i first tries i - 1, which vertex i - 1 owns, so each round descends
        // through every earlier vertex, finds no free right vertex there and goes back up to take i.
        let chain = (0..<300).map { $0 == 0 ? [0] : [$0 - 1, $0] }
        #expect(try generatedMatching(chain, rightCount: 300) == Array(0..<300))
    }

    @Test("a check of every graph of up to three by three finds no violation and every run ends", arguments: 0...3)
    func checksEverySmallGraph(leftCount: Int) throws {
        for rightCount in 0...3 {
            for graph in BipartiteGraphs.all(leftCount: leftCount, rightCount: rightCount) {
                let numbered = graph.map { $0.map { $0 + 1 } }
                let defect = try violation(numbered, rightCount: rightCount)
                #expect(defect == nil, "\(graph): \(defect ?? "")")
            }
        }
    }

    @Test("a check of graphs with repeated candidates and augmenting paths through every vertex finds no violation")
    func checksRepeatedCandidatesAndLongPaths() throws {
        for (graph, rightCount) in [([[2, 1, 1], [1, 1], [3, 1]], 3), ([[1, 2], [2, 3], [3, 4], [4]], 4),
                                    ([[1, 2], [1, 2], [2, 1]], 2)] {
            let defect = try violation(graph, rightCount: rightCount)
            #expect(defect == nil, "\(graph): \(defect ?? "")")
        }
    }

    @Test("a check rejects a candidate that names no right vertex, and offsets that do not cover the candidates")
    func rejectsMalformedGraphs() throws {
        for configuration in [BipartiteMatching.Configuration(leftCount: 1, rightCount: 1, offsets: [0, 1], targets: [2]),
                              BipartiteMatching.Configuration(leftCount: 1, rightCount: 1, offsets: [0, 0], targets: [1])] {
            let scenario = BipartiteMatching.Machine.ValidationScenario.run(
                "malformed", configuration: configuration,
                checking: Set(BipartiteMatching.Machine.Property.allCases))
            #expect(throws: ExplorationError.assumptionViolated) { try scenario.checkReport(maximumStates: 64) }
        }
    }
}
