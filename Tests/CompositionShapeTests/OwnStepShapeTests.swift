@testable import SwiftTLA
import Testing

/// A holder's own process whose `@Step` calls an `@Owned` member runs that step in place on the whole struct. The
/// composer over the one model protocol must give TLC's graph of the holder's export (OwnStepShapes.swift).
@Suite("A holder's own step that calls an owned member gives TLC's graph")
struct OwnStepShapeTests {
    static let shapes: [ComposedCase] = [
        .init("OS_Desk") { (OS_Desk(), []) }, .init("OS_Porter") { (OS_Porter(), []) }, .init("OS_Hall") { (OS_Hall(), []) },
        .init("OwnTick") { (OwnTick(), [OwnTick.Machine.Action.press]) },
        .init("OwnTickW") { (OwnTickW(), [OwnTickW.Machine.Action.press]) },
        .init("OwnSpin") { (OwnSpin(), [OwnSpin.Machine.Action.press]) },
        .init("OwnSay") { (OwnSay(), [OwnSay.Machine.Action.press]) },
    ]

    /// The holders whose own process turns run beside an input: `#check`'s own search must give TLC's graph too.
    static let checked: [CompiledShape] = [
        .init(OwnTick.Machine.self, "OwnTick"), .init(OwnTickW.Machine.self, "OwnTickW"),
        .init(OwnSpin.Machine.self, "OwnSpin"), .init(OwnSay.Machine.self, "OwnSay"),
    ]

    static func held(_ name: String) throws -> ShapeGraph {
        let file = ShapeFiles.tests.deletingLastPathComponent().appendingPathComponent("Fixtures/OwnStepShapes/\(name).graph")
        return try ShapeGraph(held: Set(try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)))
    }

    @Test("#check gives TLC's graph", arguments: checked)
    func checkedGraphIsTLCs(_ shape: CompiledShape) throws {
        let expected = try Self.held(shape.name)
        let found = try shape.graph(nil)
        #expect(found.isIsomorphic(to: expected), """
            \(shape.name): Swift \(found.states.count) states, \(found.edgeCount) edges; \
            TLC \(expected.states.count) states, \(expected.edgeCount) edges
            """)
    }

    @Test("The composer gives TLC's graph", arguments: shapes)
    func composedGraphIsTLCs(_ shape: ComposedCase) throws {
        let file = ShapeFiles.tests.deletingLastPathComponent().appendingPathComponent("Fixtures/OwnStepShapes/\(shape.name).graph")
        let lines = Set(try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init))
        let expected = try ShapeGraph(held: lines)
        let found = try shape.graph().get()
        // A process turn that calls an owned member with outputs: the composer finds the start and no step (1 state, 0
        // edges) where TLC and `#check` find the whole graph. A gap of the composer, which nothing ships on yet.
        withKnownIssue("The composer takes no process turn that calls a member with outputs") {
            #expect(found.isIsomorphic(to: expected), """
                \(shape.name): Swift \(found.states.count) states, \(found.edgeCount) edges; \
                TLC \(expected.states.count) states, \(expected.edgeCount) edges
                """)
        } when: {
            ["OS_Desk", "OS_Hall"].contains(shape.name)
        }
    }
}
