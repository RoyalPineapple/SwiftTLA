import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

extension CheckedOutputTLCTests {
    /// Owned copies made with a linked service, closed while their call may still be queued: TLC's graph of the export
    /// is the graph held in Tests/Fixtures/ComposedGraphs. A hand-written explorer of the Swift source gives the same
    /// graph. The Swift checker is held to it once the one runtime runs owned copies; today's system machine refuses
    /// the model. With COMPOSED_GRAPHS_RECORD=1 the test writes the graph instead.
    @Test func ownedCallerCopiesRetireTheirCalls() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("SwiftTLATests/Semantics/OwnedCallerCopiesFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path, copies: ["callers": 2])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "OwnedCallerHall" })
        let found = try graph(model, count: Self.ownedCallerHallStates)
        let held = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/ComposedGraphs/OwnedCallerHall.graph")
        if ProcessInfo.processInfo.environment["COMPOSED_GRAPHS_RECORD"] == "1" {
            try Data((found.sorted().joined(separator: "\n") + "\n").utf8).write(to: held)
            return
        }
        #expect(try found == composed("OwnedCallerHall", found))
        print("Semantic probe · owned-caller-copies · TLC=\(Self.ownedCallerHallStates) states, closed callers' calls retired")
    }

    static let ownedCallerHallStates = 117
}
