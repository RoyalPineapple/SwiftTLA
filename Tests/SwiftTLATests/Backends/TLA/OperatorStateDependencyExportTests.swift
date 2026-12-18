import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct OperatorStateDependencyExportTests {
    @Test("Formal checks preserve state dependency through helper calls and recursive parameter demand")
    func preservesStateDependency() throws {
        func call(_ name: String, _ arguments: StateExpr...) -> StateExpr {
            .operatorApplication(.reference(name, arity: arguments.count), arguments.map { .value($0) })
        }
        let marked: StateExpr = .variable("marked")
        let stateRead = call("ReadRelay")
        let recursionParameters: [FormalParameter] = [
            .value("again", typeName: "Bool"), .value("subject", typeName: "Bool"),
        ]
        let again: StateExpr = .variable("again")
        let subject: StateExpr = .variable("subject")
        func invariant(_ name: String, _ body: StateExpr) -> NamedStatePredicate {
            NamedStatePredicate(name: name, body: body, reference: .init(name: name))
        }
        let spec = TLASpec(
            name: "OperatorStateDependency",
            variables: [NamedVar(name: "marked", initialization: .value(.bool(true)), generatedSwiftType: "Bool", origin: .source)],
            actions: [NamedAction(name: "ClearMark", body: .assign(.named("marked"), .bool(false)))],
            invariants: [
                invariant("ReadsThroughHelper", stateRead),
                invariant("ReadsDemandedArgument", call("KeepSecond", .bool(true), marked)),
                invariant("IgnoresFirstArgument", call("KeepSecond", marked, .bool(true))),
                invariant("ReadsThroughRecursion", call("RecurRelay", .bool(true), marked)),
            ],
            temporalProperties: [NamedTemporal(name: "AlwaysReadsMark", expr: .always(stateRead), bindings: [],
                reference: .init(name: "AlwaysReadsMark"))],
            formalOperatorDefinitions: [
                FormalOperatorDefinition(name: "ReadMark", parameters: [], body: marked),
                FormalOperatorDefinition(name: "ReadRelay", parameters: [], body: call("ReadMark")),
                FormalOperatorDefinition(name: "KeepSecond",
                    parameters: [.value("ignored", typeName: "Bool"), .value("used", typeName: "Bool")],
                    body: .variable("used")),
                FormalOperatorDefinition(name: "RecurRelay", parameters: recursionParameters, body: call("RecurOnce", again, subject)),
                FormalOperatorDefinition(name: "RecurOnce", parameters: recursionParameters,
                    body: .ifThenElse(again, call("RecurRelay", .bool(false), subject), subject)),
            ]
        )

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
