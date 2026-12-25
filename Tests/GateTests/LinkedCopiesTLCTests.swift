import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// TLC's graph of each linked-copies case in Tests/Fixtures/LinkedCopies (read with the shapes' M_NNN) is the graph
/// held beside it, which the composer is held to in Tests/LinkedCompositionTests. With COMPOSITION_SHAPES_RECORD=1 the
/// test writes the graphs instead.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["FINITE_GRAPH_TOOL_ROOT"] != nil))
struct LinkedCopiesTLCTests {
    static let cases = CompositionShapeTLCTests.tests.appendingPathComponent("Fixtures/LinkedCopies")

    /// T_LC_Uneven's source is compiled with the shapes (Tests/CompositionShapeTests/UnevenSends.swift); its graph is held
    /// here with the others.
    /// T_OC_CloseNNS and T_OC_ClosePNA too (Tests/CompositionShapeTests/OwnedRemoval.swift).
    static func source(_ name: String) -> URL {
        let shapes = CompositionShapeTLCTests.tests.appendingPathComponent("CompositionShapeTests")
        switch name {
        case "T_LC_Uneven": return shapes.appendingPathComponent("UnevenSends.swift")
        case "T_OC_CloseNNS", "T_OC_ClosePNA": return shapes.appendingPathComponent("OwnedRemoval.swift")
        default: return cases.appendingPathComponent(name + ".swift")
        }
    }

    @Test(arguments: ["T_LC_Reopen", "T_LC_Uneven", "T_OC_CloseNNS", "T_OC_ClosePNA"])
    func tlcGraphIsTheHeldGraph(_ name: String) throws {
        func read(_ url: URL) throws -> (file: String, source: String) {
            (url.path, try String(contentsOf: url, encoding: .utf8))
        }
        let sources = [
            try read(Self.source(name)),
            try read(CompositionShapeTLCTests.shapes.appendingPathComponent("M_NNN.swift")),
            try read(CompositionShapeTLCTests.shapes.appendingPathComponent("M_NNS.swift")),
            try read(CompositionShapeTLCTests.shapes.appendingPathComponent("M_PNA.swift")),
            try read(CompositionShapeTLCTests.shapes.appendingPathComponent("Common.swift")),
        ]
        let result = Gate.check(sources: sources, copies: ["ms": 2])
        let model = try #require(result.models.first { $0.name.swift == name }, "\(result.diagnostics)")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let found = try CompositionShapeTLCTests().graph(of: model, using: CheckedOutputTLCTests())
        let file = Self.cases.appendingPathComponent(name + ".graph")
        if CompositionShapeTLCTests.recording {
            try Data((found.sorted().joined(separator: "\n") + "\n").utf8).write(to: file)
            return
        }
        let expected = Set(try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init))
        let onlyTLC = found.subtracting(expected).sorted(), onlyHeld = expected.subtracting(found).sorted()
        #expect(found == expected, "\(name): only TLC \(onlyTLC), only held \(onlyHeld)")
        if found == expected, name == "T_LC_Reopen" || name == "T_LC_Uneven" {
            print("Semantic probe · linked-copies-\(name == "T_LC_Uneven" ? "uneven" : "reopen") · TLC=the held graph of \(name)")
        }
    }
}
