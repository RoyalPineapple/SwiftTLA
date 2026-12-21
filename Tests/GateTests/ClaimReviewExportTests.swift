import Foundation
import SwiftTLACheckedModel
import SwiftTLAGateCore
import Testing

extension CheckedOutputTLCTests {
    @Test func managedClaimReview() throws {
        let models = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/EngineModels")
        let sources = try ["AdmissionRules", "ClaimInspection", "ClaimResolution", "ClaimReview"].map { name in
            let file = models.appendingPathComponent(name + ".swift")
            return (file.path, try String(contentsOf: file, encoding: .utf8))
        }
        let result = Gate.check(sources: sources.map { (file: $0.0, source: $0.1) })
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "ClaimReview" })
        // Four stop policies. For each, idle keeps the last three booleans. Reachability
        // knows only the probe bit, invariants also know the goal, temporal requires a probe.
        let lines = try graph(model, count: 4 * (8 + 2 + 4 + 4))
        let expected = try composed("ClaimReview", lines)
        // TLC may print record fields in intern order. Both records here contain
        // only booleans and phase names. Preserve each field/value pair and every edge.
        let canonical = lines.map { line in
            line.replacing(/\[([^\[\]]+)\]/) { match in
                "[" + match.1.split(separator: ",").sorted().joined(separator: ",") + "]"
            }
        }
        #expect(Set(canonical) == expected)
    }
}
