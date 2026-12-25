@testable import SwiftTLA
import Testing

/// A holder's own process whose `@Step` calls an `@Owned` member runs that step in place on the whole struct. The
/// composer over the one model protocol must give TLC's graph of the holder's export (OwnStepShapes.swift).
@Suite("A holder's own step that calls an owned member gives TLC's graph")
struct OwnStepShapeTests {
    static let shapes: [ComposedCase] = [
        .init("OS_Desk") { (OS_Desk(), []) }, .init("OS_Porter") { (OS_Porter(), []) }, .init("OS_Hall") { (OS_Hall(), []) },
        .init("OS_Reader") { (OS_Reader(), [OS_Reader._Action.mark]) },
    ]

    /// Each holder as the composed Checker checks it from the author's struct alone (`AuthorModelRun`), and the verdict
    /// TLC gives with deadlock checked: a process that can never finish is stuck.
    static let checked: [(shape: AuthorModelShape, verdict: String)] = [
        (.init("OS_Desk", { OS_Desk() }, inputs: []), "holds"),
        (.init("OS_Porter", { OS_Porter() }, inputs: []), "deadlock"),
        (.init("OS_Hall", { OS_Hall() }, inputs: []), "deadlock"),
        (.init("OS_Reader", { OS_Reader() }, inputs: [.mark]), "holds"),
    ]

    @Test("The composer gives TLC's graph", arguments: shapes)
    func composedGraphIsTLCs(_ shape: ComposedCase) throws {
        let file = ShapeFiles.tests.deletingLastPathComponent().appendingPathComponent("Fixtures/OwnStepShapes/\(shape.name).graph")
        let lines = Set(try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init))
        let expected = try ShapeGraph(held: lines)
        let found = try shape.graph().get()
        #expect(found.isIsomorphic(to: expected), """
            \(shape.name): Swift \(found.states.count) states, \(found.edgeCount) edges; \
            TLC \(expected.states.count) states, \(expected.edgeCount) edges
            """)
    }

    @Test("The composed Checker, asking the struct, gives TLC's graph and verdict", arguments: checked.indices)
    func checkerGraphIsTLCs(_ index: Int) throws {
        let (shape, verdict) = Self.checked[index]
        let file = ShapeFiles.tests.deletingLastPathComponent().appendingPathComponent("Fixtures/OwnStepShapes/\(shape.name).graph")
        let lines = Set(try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init))
        let expected = try ShapeGraph(held: lines)
        let composition = try #require(shape.composition(), "\(shape.name): a member the composer can't read")
        let run = try AuthorModelRun(ComposedAuthorModel(composition), budget: 100_000)
        let found = run.graph
        let said = run.verdict.map { "\($0)" } ?? "none"
        #expect(said.hasPrefix(verdict), "\(shape.name): verdict \(said)")
        // A stuck state ends the search where it is found, so only a check that holds explores TLC's whole graph.
        guard verdict == "holds" else { return }
        #expect(found.isIsomorphic(to: expected), """
            \(shape.name): Checker \(found.states.count) states, \(found.edgeCount) edges; \
            TLC \(expected.states.count) states, \(expected.edgeCount) edges
            """)
    }
}
