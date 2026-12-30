import SwiftParser
import SwiftSyntax
import Testing
@_spi(Checking) @testable import SwiftTLA
@testable import CheckFixtures
@testable import SwiftTLACompiler

/// A model whose own part is only `@Outputs(of:)` methods that send outputs of its own: no state and no actions.
struct OutputsOnlyParentTests {
    @Test("An owned member's output becomes the model's own output in the same turn: three states")
    func ownedCheck() throws {
        let report = try CheckRequest<_CheckedSubject<OwnedAnnouncer>>("owned announcer", checking: [], deadlock: nil)
            .checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish:\n\(report)")
            return
        }
        #expect(graph.states.count == 3, "\(report)")
        #expect(graph.transitions.values.map(\.count).reduce(0, +) == 2, "\(report)")
    }

    @Test("A linked member's output becomes the model's own output when the model takes it: five states")
    func linkedCheck() throws {
        let report = try CheckRequest<_CheckedSubject<LinkedAnnouncer>>("linked announcer", checking: [], deadlock: nil)
            .checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish:\n\(report)")
            return
        }
        #expect(graph.states.count == 5, "\(report)")
        #expect(graph.transitions.values.map(\.count).reduce(0, +) == 5, "\(report)")
    }

    @Test("The actor hands the model's own output to the application, once")
    func ownedActor() async throws {
        let said = Locked<[_CheckedSubject<OwnedAnnouncer>.Output]>([])
        let actor = try await _CheckedSubject<OwnedAnnouncer>.Actor { output, _, _ in said.withLock { $0.append(output) } }
        try await actor.settle()
        #expect(said.withLock { $0 } == [.announced])
        #expect(try await actor.model.arrival.moves == 2)
    }

    @Test("The actor takes the linked member's output later and hands the announcement on, once")
    func linkedActor() async throws {
        let said = Locked<[_CheckedSubject<LinkedAnnouncer>.Output]>([])
        let actor = try await _CheckedSubject<LinkedAnnouncer>.Actor { output, _, _ in said.withLock { $0.append(output) } }
        try await actor.settle()
        #expect(said.withLock { $0 } == [.announced])
        #expect(try await actor.model.$arrival.member.moves == 2)
    }

    @Test("A model without members that declares outputs still needs a step to send them", arguments: [
        ("@TLAModel struct Silent { @Outputs enum Output { case said }\n private(set) var count = 0 }",
         "Outputs require independent @Action methods"),
        ("@TLAModel struct Empty { @Outputs enum Output { case said } }",
         "Declare a state property or an @Action"),
    ])
    func outputsWithoutSteps(source: String, reason: String) throws {
        let model = try #require(Parser.parse(source: source).statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
        #expect { _ = try ModelSourceCompiler.parseForExpansion(model).model } throws: { error in
            String(describing: error).contains(reason)
        }
    }
}
