import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct OperatorStateDependencyExportTests {
    @Test("Formal checks preserve state dependency through helper calls and recursive parameter demand")
    func preservesStateDependency() throws {
        let marked = Var<Bool>("marked")
        let stateRead = FormalCall(as: Bool.self, "ReadRelay")
        let demanded = FormalCall(as: Bool.self, "KeepSecond", true, marked)
        let ignored = FormalCall(as: Bool.self, "KeepSecond", marked, true)
        let recursive = FormalCall(as: Bool.self, "RecurRelay", true, marked)
        let recursionParameters: [FormalParameter] = [
            .value("again", typeName: "Bool"), .value("subject", typeName: "Bool"),
        ]
        let again: StateExpr = .variable("again")
        let subject: StateExpr = .variable("subject")
        let recurOnce = FormalCall(as: Bool.self, "RecurOnce", again, subject)
        let finish = FormalCall(as: Bool.self, "RecurRelay", false, subject)
        let spec = TLASpec("OperatorStateDependency") {
            Variable(marked, true)
            FormalDefinition("ReadMark", parameters: [], body: marked)
            FormalDefinition("ReadRelay", parameters: [], body: FormalCall(as: Bool.self, "ReadMark"))
            FormalDefinition("KeepSecond", parameters: [.value("ignored", typeName: "Bool"), .value("used", typeName: "Bool")],
                body: StateExpr.variable("used"))
            FormalDefinition("RecurRelay", parameters: recursionParameters, body: recurOnce)
            FormalDefinition("RecurOnce", parameters: recursionParameters,
                body: StateExpr.if(again, then: finish.stateExpr, else: subject))
            SwiftTLA.Action("ClearMark") { marked.becomes(false) }
            Invariant("ReadsThroughHelper") { stateRead }
            Invariant("ReadsDemandedArgument") { demanded }
            Invariant("IgnoresFirstArgument") { ignored }
            Invariant("ReadsThroughRecursion") { recursive }
            Always("AlwaysReadsMark", stateRead)
        }

        let bundle = try spec.compile().productExport().tlaBundle
        let lines = bundle.tla.split(separator: "\n")
        let configLines = bundle.cfg.split(separator: "\n").map(String.init)
        #expect(lines.contains("ReadMark == marked"))
        #expect(lines.contains("ReadRelay == ReadMark"))
        #expect(lines.contains("KeepSecond(ignored, used) == used"))
        #expect(lines.contains {
            $0.hasPrefix("RECURSIVE ") && $0.contains("RecurRelay(_, _)") && $0.contains("RecurOnce(_, _)")
        })
        #expect(lines.contains { $0.hasPrefix("RecurRelay(") && $0.contains(" == RecurOnce(") })
        #expect(lines.contains { $0.hasPrefix("RecurOnce(") && $0.contains("THEN RecurRelay(FALSE, ") })

        // A state argument in the first slot has no effect on KeepSecond's result. TLC needs a state-level
        // invariant to retain an initial-state witness, so only that otherwise constant check gets the extra equality.
        for (name, operand, usesState) in [
            ("ReadsThroughHelper", "ReadRelay", true),
            ("ReadsDemandedArgument", "KeepSecond(TRUE, marked)", true),
            ("IgnoresFirstArgument", "KeepSecond(marked, TRUE)", false),
            ("ReadsThroughRecursion", "RecurRelay(TRUE, marked)", true),
        ] {
            let invariant = try #require(lines.first { $0.hasPrefix("\(name) == ") })
            #expect(invariant.contains(operand), "\(invariant)")
            #expect(invariant.contains("/\\ (marked = marked)") == !usesState, "\(invariant)")
            #expect(configLines.contains("INVARIANT \(name)"))
        }
        #expect(lines.contains { $0.hasPrefix("ClearMark == ") && $0.contains("marked' = FALSE") })
        #expect(lines.contains { $0.hasPrefix("AlwaysReadsMark == ") && $0.contains("[]") && $0.contains("ReadRelay") })
        #expect(configLines.contains("PROPERTY AlwaysReadsMark"))
    }
}
