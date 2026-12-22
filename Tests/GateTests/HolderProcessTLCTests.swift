import Foundation
import SwiftTLAGateCore
import Testing

extension CheckedOutputTLCTests {
    /// A holder's own process beside an owned member it leaves alone, and beside a linked one. The Swift checker's
    /// counts for the same fixtures are in `ProcessMemberModelTests.holderRunsItsOwnProcess`.
    @Test func aHolderRunsItsOwnProcess() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("SwiftTLATests/Semantics")
        let file = folder.appendingPathComponent("HolderProcessFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        for (name, states, edges) in [("HolderImplicitOwnField", 2, 1), ("HolderLinkedAwait", 5, 4)] {
            let model = try #require(result.models.first { $0.name.swift == name }, "\(result.diagnostics)")
            let found = try graph(model, count: states)
            #expect(found.filter { $0.contains("-> ") && !$0.contains(" -Terminating-> ") }.count == edges, "\(name)")
        }
    }
}
