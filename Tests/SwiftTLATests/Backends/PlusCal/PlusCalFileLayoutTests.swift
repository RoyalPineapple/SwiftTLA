import Testing
import TLAPlusSyntax
@testable import SwiftTLA
@testable import SwiftTLACompiler
import SwiftTLAMacros

/// The exported PlusCal file has the translator's standard layout: the algorithm in the module's
/// comment, then our translation between `\* BEGIN TRANSLATION` and `\* END TRANSLATION`.
@Suite("PlusCal file layout")
struct PlusCalFileLayoutTests {
    private enum ProcedureName: String, CaseIterable {
        case work
    }

    private func exportedFile() throws -> String {
        let output = Var<Int>("output")
        let algorithm = Algorithm("Layout") {
            Procedure(ProcedureName.work, parameters: Int.self, scoped: { value, _ in
                Do(TestControlLabel.enter) {
                    Assign(output, to: value.expr)
                    Return()
                }
            })
            Do(TestControlLabel.start) { Call(ProcedureName.work, with: 7) }
            Do(TestControlLabel.finished) { Stop() }
        }
        return try TLASpec("Layout") {
            FormalDefinition("Limit", parameters: [], body: .value(.int(7)))
            Variable(output, 0)
            algorithm
            Invariant("Bounded") {
                StateExpr.lessOrEqual(.variable("output"), .operatorApplication(.reference("Limit", arity: 0), []))
            }
        }.compile().productExport().plusCalBundle().root.tla
    }

    @Test("The translation follows the algorithm and precedes the properties")
    func sectionOrder() throws {
        let lines = try exportedFile().split(separator: "\n").map(String.init)
        let algorithm = try #require(lines.firstIndex { $0.hasPrefix("(*--algorithm") })
        let commentEnd = try #require(lines.firstIndex(of: "} *)"))
        let begin = try #require(lines.firstIndex(of: "\\* BEGIN TRANSLATION"))
        let end = try #require(lines.firstIndex(of: "\\* END TRANSLATION"))
        let limit = try #require(lines.firstIndex { $0.hasPrefix("Limit ==") })
        let property = try #require(lines.firstIndex { $0.hasPrefix("Bounded ==") })
        #expect(limit < algorithm)
        #expect(algorithm < commentEnd && commentEnd + 1 == begin && begin < end && end < property)
        let translation = lines[(begin + 1)..<end]
        for declaration in ["VARIABLES ", "Init ==", "Next ==", "Spec =="] {
            #expect(translation.contains { $0.hasPrefix(declaration) }, "missing \(declaration)")
        }
        #expect(translation.contains { $0.hasPrefix("VARIABLES ") && $0.contains("stack") })
    }

    @Test("Every operator of the exported file is defined once")
    func definedOnce() throws {
        let definitions = try exportedFile().split(separator: "\n").compactMap { line -> Substring? in
            guard line.first?.isWhitespace == false, let end = line.range(of: " ==") else { return nil }
            return line[..<end.lowerBound].prefix { $0 != "(" }
        }
        #expect(Set(definitions).count == definitions.count, "\(definitions)")
        #expect(definitions.contains("Init") && definitions.contains("Limit") && definitions.contains("Bounded"))
    }

    @Test("A declaration after the translation that the translation uses stays in the translation")
    func usedDeclarationStaysInTranslation() throws {
        var body = [
            "CONSTANT N", "ASSUME N > 0", "", "VARIABLES x", "", "Limit == N", "", "Inv == x \\in 0..N", "",
            "Init ==\n  /\\ x = 0\n  /\\ Inv", "", "Next ==\n  \\/ x' = Limit\n  \\/ x' = 0", "", "Other == x = 0"
        ].map(TLAModuleSource.Section.rendered)
        let x = try IdentifierSyntax(validating: "x")
        body[3] = try .syntax(DeclListSyntax([.variables(VariablesDeclSyntax([x]))]))
        let sections = try PlusCalTranslationSection.split(body: body,
            before: ["CONSTANT N", "ASSUME N > 0", "Limit == 1 + (N - 1)"],
            after: ["Inv == x \\in 0..N", "Other == x = 0"])
        #expect(sections.after == ["Other == x = 0"])
        #expect(sections.translation.first == body[3])
        #expect(sections.translation.map(\.text).joined(separator: "\n") == """
            VARIABLES x

            Inv == x \\in 0..N

            Init ==
              /\\ x = 0
              /\\ Inv

            Next ==
              \\/ x' = Limit
              \\/ x' = 0
            """)
    }

    @Test("The selected start and matching specification survive replacement of the translation")
    func selectedInitialDeclarationsStayOutsideTranslation() throws {
        let model = try compiledFixture(InvariantInitialStatesModel.self, in: "InvariantInitialStatesFixtures.swift")
        let plusCal = try model.render().plusCalBundle()
        let lines = plusCal.tla.split(separator: "\n")
        let begin = try #require(lines.firstIndex(of: "\\* BEGIN TRANSLATION"))
        let end = try #require(lines.firstIndex(of: "\\* END TRANSLATION"))
        let translation = lines[(begin + 1)..<end]
        let after = lines[(end + 1)...]
        #expect(translation.contains("Init =="))
        #expect(!translation.contains { $0.contains("AllowedInitial") })
        #expect(translation.contains("Spec =="))
        #expect(translation.contains("  /\\ Init"))
        let invariant = try #require(after.firstIndex { $0.hasPrefix("AllowedInitial ==") })
        let start = try #require(after.firstIndex(of: "__SwiftTLASelectedInit =="))
        let spec = try #require(after.firstIndex(of: "__SwiftTLASelectedSpec =="))
        #expect(invariant < start && start < spec)
        #expect(after[start..<spec].contains { $0.contains("AllowedInitial") })
        #expect(after[spec + 1] == "  /\\ __SwiftTLASelectedInit")
        #expect(plusCal.cfg.hasPrefix("SPECIFICATION __SwiftTLASelectedSpec\n"))
    }

    @Test("authored PlusCal captures contextual field writes and publishes each updated record")
    func contextualFieldWrites() throws {
        let fields = ["DOMAIN", "_", "WF_", "SwiftTLA_PlusCalField_DOMAIN", "ordinary"]
        let values = ["payload.SwiftTLA_PlusCalField_DOMAIN", "payload.SwiftTLA_PlusCalField__",
            "payload.SwiftTLA_PlusCalField_WF_", "write ordinary lookalike", "leave the next field alone"]
        let record = TLARecord(fields.map { .init($0, .string("initial")) })
        let writes: [AlgorithmComponentModel] = zip(fields, values).enumerated().map { index, pair in
            .step(.init(label: .init(name: "write\(index)"), statements: [
                .set(target: .field(.root("payload"), pair.0), value: .value(.string(pair.1)))
            ]))
        }
        let algorithm = Algorithm(model: .init(name: "ContextualPlusCalSelectors", components: [
            .shared(.init(root: "payload", initialization: .value(.record(record))))
        ] + writes + [.step(.init(label: .init(name: "finish"), statements: [.stop]))]))
        let source = try renderedSourceAlgorithmPlusCal(algorithm)
        let boundary = try #require(source.range(of: "\\* BEGIN TRANSLATION"))
        let authored = source[..<boundary.lowerBound].split(separator: "\n").map(String.init)
        let initial = #"  payload = [__tla_fn_0 \in {"DOMAIN", "SwiftTLA_PlusCalField_DOMAIN", "WF_", "_", "ordinary"} |-> "initial"];"#
        #expect(authored.contains(initial), "Authored PlusCal lines \(authored)")

        let bodyStart = try #require(authored.firstIndex(of: "{"), "Authored PlusCal lines \(authored)")
        let actual = Array(authored.dropFirst(bodyStart + 1).prefix { $0 != "}" })
        let expected = zip(fields, values).enumerated().flatMap { index, pair in
            let binding = "__atomic_\(index)"
            return [
                "  write\(index):",
                #"    with (\#(binding) = [payload EXCEPT !["\#(pair.0)"] = "\#(pair.1)"]) {"#,
                "      payload := \(binding);",
                "    };"
            ]
        } + ["  finish:", "    goto Done;"]
        #expect(actual == expected, "Authored PlusCal body \(actual)")
    }

    @Test("translation marks preserve standalone comments and normalize the split's blank separators")
    func translationTriviaBoundaries() throws {
        let x = try IdentifierSyntax(validating: "x")
        let body: [TLAModuleSource.Section] = [
            .trivia([]), .trivia(.lineComment(#"\* payload.SwiftTLA_PlusCalField_DOMAIN"#)), .rendered(""),
            .syntax(DeclListSyntax([.variables(try VariablesDeclSyntax([x]))])), .trivia([]),
            .trivia(.blockComment("(* payload.SwiftTLA_PlusCalField_WF_ *)")), .rendered("")
        ]
        let sections = try PlusCalTranslationSection.split(body: body, before: [], after: [])
        let module = TLAModuleSource(name: "Boundary", extends: [], sections: PlusCalTranslationSection.markedSections(sections.translation))
        #expect(module.text == #"""
            ---- MODULE Boundary ----
            \* BEGIN TRANSLATION
            \* payload.SwiftTLA_PlusCalField_DOMAIN

            VARIABLES x

            (* payload.SwiftTLA_PlusCalField_WF_ *)
            \* END TRANSLATION
            ====

            """#)

        let empty = try PlusCalTranslationSection.split(body: [.trivia([]), .rendered("")], before: [], after: [])
        let emptyModule = TLAModuleSource(name: "Boundary", extends: [], sections: PlusCalTranslationSection.markedSections(empty.translation))
        #expect(emptyModule.text == #"""
            ---- MODULE Boundary ----
            \* BEGIN TRANSLATION
            \* END TRANSLATION
            ====

            """#)
    }
}
