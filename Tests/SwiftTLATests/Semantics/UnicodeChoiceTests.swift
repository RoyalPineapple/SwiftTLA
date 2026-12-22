import SwiftTLA
import Testing
import UpstreamParity

struct UnicodeChoiceTests {
    @Test("CHOOSE compares original UTF-8 bytes beside a non-ASCII candidate",
          .enabled(if: pinnedTLCIsInstalled))
    func choosesByOriginalByteOrder() throws {
        // 0x7A precedes 0xC3. Comparing TLC's encoded strings as written would place the
        // encoded non-ASCII candidate first because its escape prefix starts with 0x5F.
        var machine = try UnicodeChoice.Machine.makeMachine()
        try machine.send(.pick)
        try #require(machine.state.selected == FormalString(formalString: "z"))

        let scenario = CheckRequest<UnicodeChoice.Machine>("UnicodeChoice", checking: [.SelectsZ])
        let rendered = try checkedScenario(scenario, in: "UnicodeChoiceFixtures.swift")
        let (distinct, output) = try pinnedTLCDistinctStates(rendered, id: "unicode-choice", checking: ["SelectsZ"])
        try #require(distinct == 2, "\(output)")
        print("Semantic probe · unicode-choice · native=z · TLC=completed")

        let bundle = try rendered.tlaBundle(checking: ["SelectsZ"], checkDeadlock: false)
        let source = bundle.root.tla
        let calls = source.matches(of: #/: LET (\w+) == SwiftUTF8\((\w+)\) IN LET (\w+) == SwiftUTF8\((\w+)\)/#)
        let call = try #require(calls.first, "The reached CHOOSE must use the dynamic string order")
        try #require(calls.count == 1)
        var reversed = source
        reversed.replaceSubrange(call.range,
            with: ": LET \(call.1) == SwiftUTF8(\(call.4)) IN LET \(call.3) == SwiftUTF8(\(call.2))")
        try #require(bundle.imports.isEmpty)
        let result = try pinnedTLCRun(modules: [(bundle.root.name, reversed)], root: bundle.root.name,
            cfg: bundle.cfg, id: "unicode-choice-reversed")
        try #require(result.outcome == .safetyViolation, "\(result.output)")
        try #require(result.output.contains("Invariant SelectsZ is violated"), "\(result.output)")
        print("Semantic probe · unicode-choice-reversed · TLC=safetyViolation")
    }
}
