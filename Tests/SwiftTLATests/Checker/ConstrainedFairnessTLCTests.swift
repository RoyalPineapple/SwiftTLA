import SwiftTLA
import Testing
import UpstreamParity

struct ConstrainedFairnessTLCTests {
    @Test("Pinned TLC distinguishes state safety from a temporal property with no fair behavior",
          .enabled(if: pinnedTLCIsInstalled))
    func selectedPropertiesKeepTheirClassification() throws {
        typealias Machine = ConstrainedFairIncrement.Machine
        let scenario = CheckRequest<Machine>("both", checking: [.negative, .eventuallyHundred], deadlock: nil)
        let rendered = try checkedScenario(scenario, in: "ConstrainedFairnessFixtures.swift")
        let names = ConstrainedFairIncrement.Machine.formalPropertyNames
        let negative = try #require(names[.negative])
        let eventual = try #require(names[.eventuallyHundred])
        try #require(negative != eventual)

        // x starts at 0. No fair execution stays in 0...2, but [] (x < 0)
        // is already false at Init. TLC checks top-level state safety separately.
        let cases: [(String, Set<String>, TLCExecutionOutcome)] = [
            ("negative", [negative], .safetyViolation),
            ("eventual", [eventual], .completed),
            ("combined", [negative, eventual], .safetyViolation),
        ]
        for (name, selection, expected) in cases {
            let bundle = try rendered.tlaBundle(checking: selection, checkDeadlock: false)
            let result = try pinnedTLCRun(bundle: bundle, id: "constrained-\(name)")
            try #require(result.outcome == expected, "\(name): \(result.output)")
            if expected == .safetyViolation {
                try #require(result.output.contains(negative) && result.output.contains("x = 0"), "\(result.output)")
            } else {
                // A completed check only means TLC did not find a violating behavior.
                try #require(result.output.contains("3 distinct states found"), "\(result.output)")
            }
            print("Semantic probe · constrained-\(name) · TLC=\(result.outcome)")
        }
    }
}
