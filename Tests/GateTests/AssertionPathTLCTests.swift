import Foundation
import SwiftTLAGateCore
import Testing

extension CheckedOutputTLCTests {
    /// TLC's labelled edges of the comparison export, which guards each path by its assertions, past the state
    /// where an assertion fails. `AssertionPathTests` holds the
    /// machine to the same edges: a false assertion removes the path it is on and no other.
    @Test func assertionPathsHaveTheMachinesEdges() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("SwiftTLATests/Semantics/AssertionPathFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        func edges(_ name: String, states: Int) throws -> Set<String> {
            let model = try #require(result.models.first { $0.name.swift == name }, "\(result.diagnostics)")
            return try graph(model, count: states, comparison: true)
        }

        // The choice of 1 fails its assertion; the choice of 2 keeps its edge.
        #expect(try edges("ChoicePathAssertion", states: 2) == [
            #"position="pick",value=0"#,
            #"position="pick",value=0 -pick-> position="Done",value=2"#,
            #"position="Done",value=2 -Terminating-> position="Done",value=2"#
        ])
        // The machine keeps no position for a single endless step; the export does. The step from 2 would make 3
        // and fails its assertion.
        #expect(try edges("EndlessAssertion", states: 3) == [
            #"position="bump",value=0"#,
            #"position="bump",value=0 -bump-> position="bump",value=1"#,
            #"position="bump",value=1 -bump-> position="bump",value=2"#
        ])
        // The only step appends and then fails its assertion: the start has no edge.
        let start = try edges("InPlaceAssertion", states: 1)
        #expect(start.count == 1 && start.allSatisfy { !$0.contains("->") }, "\(start)")
    }
}
