import Foundation
import SwiftTLAGateCore
import Testing

extension CheckedOutputTLCTests {
    /// TLC's graph of each holder in Tests/CompositionShapeTests/OwnStepShapes.swift is the graph held in
    /// Tests/Fixtures/OwnStepShapes, which the one runtime is held to (OwnStepShapeTests). The hand counts are in the
    /// models' comments. With COMPOSITION_SHAPES_RECORD=1 the test writes the graphs instead.
    // Hand counts of the review's holders: OwnTick 2 x 2 flags, a step for each flag from each state without it; OwnTickW
    // the walker's 3 places x ticked x pressed, with 8 walks, 6 ticks and 6 presses; OwnSpin 2 places x pressed; OwnSay
    // 4 places of its process (n 0, 1 and 2 at `tick`, then done) x 3 counts of presses: 3 ticks and 8 presses (TLC on
    // the export).
    @Test(arguments: [("OS_Desk", 4, 3), ("OS_Porter", 2, 1), ("OS_Hall", 3, 2),
                      ("OwnTick", 4, 4), ("OwnTickW", 12, 20), ("OwnSpin", 4, 6), ("OwnSay", 12, 17)])
    func ownStepGraphsAreTheHeldGraphs(name: String, states: Int, edges: Int) throws {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let file = tests.appendingPathComponent("CompositionShapeTests/OwnStepShapes.swift")
        let result = Gate.check(sources: [(file.path, try String(contentsOf: file, encoding: .utf8))])
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == name })
        if name == "OwnTickW" {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directory) }
            let (status, stdout, _) = try runTLC(model, in: directory)
            #expect(status != 0 && stdout.contains("Invariant pressAfterWalk is violated"))
            #expect(stdout.contains("State 2: <press "))
        }
        let found = try CompositionShapeTLCTests().graph(of: model, using: self, comparison: name == "OwnTickW")
        let starts = found.filter { !$0.contains(" -") }
        #expect(starts.count == 1 && found.count - starts.count == edges, "\(name): \(found.sorted())")
        let reached = Set(found.flatMap { line in line.components(separatedBy: " -").enumerated().map { index, part in
            index == 0 ? part : String(part.split(separator: ">", maxSplits: 1).last ?? "").trimmingCharacters(in: .whitespaces)
        } })
        #expect(reached.count == states, "\(name): \(reached.sorted())")
        let held = tests.appendingPathComponent("Fixtures/OwnStepShapes/\(name).graph")
        if CompositionShapeTLCTests.recording {
            try Data((found.sorted().joined(separator: "\n") + "\n").utf8).write(to: held)
        } else {
            let expected = Set(try String(contentsOf: held, encoding: .utf8).split(separator: "\n").map(String.init))
            #expect(found == expected, "\(name): only TLC \(found.subtracting(expected).sorted())")
        }
    }
}
