import Foundation
@testable import SwiftTLA
import Testing

/// A copy's message waits only for the room its own action needs (soundness review of copies holding members, F1).
/// T_LC_Uneven's copies take `ring`, which sends to `svc`, and `unlock`, which sends nothing. Three ways agree: the new
/// checker's graph is TLC's graph of the export (held in Tests/Fixtures/LinkedCopies, recorded by GateTests' LinkedCopiesTLCTests),
/// and every recorded run of the app is a path of `#check`'s graph. Before the fix, the export made `unlock` wait for
/// room in `svc`'s inbox, so `#check` and the app took steps TLC did not.
@Suite("A copy's message waits only for the room its own action needs")
struct UnevenSendsTests {
    static let shape = CompiledShape(T_LC_Uneven.Machine.self, "T_LC_Uneven", copies: ["ms": 2])

    /// The new checker's graph, the composer's, against TLC's: each edge labelled and each copy id kept.
    @Test func checkIsTLC() throws {
        let file = ShapeFiles.golden.deletingLastPathComponent().appendingPathComponent("LinkedCopies/T_LC_Uneven.graph")
        let held = Set(try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init))
        let ids = MemberID<M_Uneven>.pool(2)
        let inputs: [Any] = ids.map { T_LC_Uneven.Machine.Action.add(id: $0) }
            + ids.map { T_LC_Uneven.Machine.Action.unlock(id: $0) }
        let explored = try ComposedTop.graph(T_LC_Uneven(), inputs: inputs).get()
        let mismatch = explored.strict(.contents).mismatch(with: try StrictShapeGraph(held: held, detail: .contents))
        #expect(mismatch == nil, "\(mismatch ?? "")")
    }

    @Test func recordedRunsArePathsOfTheCheck() async throws {
        let verdict = try await Self.shape.confirmRuns(RunsStayInCheck.seeds, .machineActor)
        #expect(verdict.outside.isEmpty && verdict.stopped.isEmpty, "\(verdict)")
        #expect(verdict.steps > 0, "the runs took no step: the test confirmed nothing")
    }
}
