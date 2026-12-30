import Foundation
@testable import CheckFixtures
import SwiftTLA
import SwiftTLAGateCore
import Testing

/// The Swift checker runs the author's own `sum(values:)` with the array the holder computed. Its graph is TLC's for
/// the export, in Tests/Fixtures/ComposedGraphs/SumAsker.graph, which `CheckedOutputTLCTests` holds to TLC.
struct HolderSentGraphTests {
    @Test("A member that sums the array its holder computed has TLC's graph")
    func holderSentArray() throws {
        let file = packageRoot().appendingPathComponent("Tests/CheckFixtures/HolderSentFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        try ComposedGraphComparisonTests().compare(_CheckedSubject<SumAsker>.self, "SumAsker", result: result, copies: [:])
    }
}
