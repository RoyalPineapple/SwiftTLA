@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import Testing

/// The native checker counts a fair step as progress when the system's snapshot changes; the export counts it when a
/// variable changes. Every step of these models changes both or neither, so the two agree.
struct SnapshotVariableTests {
    /// The steps whose snapshot changes while every exported variable keeps its value, and the reverse.
    private func disagreements<Spec: SystemSpecification>(
        _: SystemSnapshot<Spec>.Type, copies: [String: Int] = [:]
    ) throws -> [String] where Spec.Configuration == EmptyModelConfiguration {
        typealias Machine = SystemSnapshot<Spec>
        let starts = try Machine.initialMachines(copies: copies)
        let first = try #require(starts.first)
        let request = CheckRequest<Machine>("variables", checking: [], deadlock: nil,
                                            starts: { _ in starts })
        let outcome = try request.checkReport(maximumStates: 5_000).outcome
        guard case .exhausted(let graph) = outcome else {
            Issue.record("The search of \(String(reflecting: Spec.self)) did not finish within 5000 states")
            return []
        }
        var found: [String] = []
        for (source, edges) in graph.transitions {
            for edge in edges {
                let changed = source != edge.target
                let exported = try first.formalProjection(of: source) != first.formalProjection(of: edge.target)
                if changed != exported { found.append("\(edge.action): snapshot \(changed), variables \(exported)") }
            }
        }
        return found
    }

    @Test("A step changes the snapshot exactly when it changes an exported variable")
    func snapshotsHaveNoHiddenState() throws {
        #expect(try disagreements(_CheckedSubject<FairTallyHolder>.self).isEmpty)
        #expect(try disagreements(_CheckedSubject<FairChoiceHolder>.self).isEmpty)
        #expect(try disagreements(_CheckedSubject<AnnouncementListener>.self).isEmpty)
        #expect(try disagreements(_CheckedSubject<FiniteDoorbell>.self).isEmpty)
        #expect(try disagreements(_CheckedSubject<LinkedCopiesRoom>.self, copies: ["lamps": 2]).isEmpty)
    }
}
