import Testing
import TLCParser
import TLAPlusSyntax
@testable import SwiftTLA

struct TypedFormalAssemblyTests {
    @Test("An instance retains ordered targets and parses only the legacy substitution operand")
    func instanceSubstitutionsRemainAttachedToTheirTargets() throws {
        let legacy = "IF ChooseFirst THEN 1 ELSE 2"
        let first = TLAExpressionSource.text(legacy)
        let second = TLAExpressionSource.reference("Limit")
        let instance = try TLAModuleSource.Section.instance("Copy", of: "Target",
            bindings: [("Source", first), ("Maximum", second)])
        let swapped = try TLAModuleSource.Section.instance("Copy", of: "Target",
            bindings: [("Source", second), ("Maximum", first)])
        guard case .syntax(let declarations) = instance,
              case .instance(let copy)? = declarations.first else {
            Issue.record("Expected a typed instance containing both operands")
            return
        }
        #expect(copy.substitutions.map(\.name.text) == ["Source", "Maximum"])
        #expect(copy.substitutions.map(\.value.expressionKind) == [.conditional, .reference])
        #expect(copy.substitutions.map(\.value.trimmedDescription) == [legacy, "Limit"])

        let base = TLAModuleSource(name: "Host", extends: ["Naturals"], body: [])
        let appended = base.appending(sections: [instance])
        #expect(appended.containsInstance(instance))
        #expect(!appended.containsInstance(swapped))
        #expect(!base.containsInstance(instance))
        #expect(appended.text == """
            ---- MODULE Host ----
            EXTENDS Naturals
            Copy == INSTANCE Target WITH Source <- \(legacy), Maximum <- Limit
            ====

            """)
    }

    @Test("Typed declarations and comment trivia retain blank lines up to the terminator")
    func moduleTriviaRetainsSectionBoundaries() throws {
        let definition = try OperatorDeclSyntax("Ready", body: .boolean(true))
        let source = TLAModuleSource(name: "ModuleTrivia", extends: ["TLC"],
            sections: [.trivia([.lineComment("\\* before Ready")]), .trivia([]),
                .syntax(DeclListSyntax([.definition(definition)])), .trivia([.lineComment("\\* after Ready")])])
        #expect(source.text == """
            ---- MODULE ModuleTrivia ----
            EXTENDS TLC
            \\* before Ready

            Ready == TRUE
            \\* after Ready
            ====

            """)
    }

    @Test("External CFG directives retain trivia between typed directives")
    func mergesReferenceDirectivesWithGeneratedSelection() throws {
        let configuration = TLCConfiguration(start: .declared,
            declarations: [.external("INIT Start\r\nNEXT Move"), .external(""),
                .external("\\* keep  spacing"), .constant("Alias", .constant("NEXT")),
                .replacement("Nat", module: "ZSequences", target: "Bound")],
            checkDeadlock: false, invariants: ["Safe"], properties: [], symmetry: [])
        let rendered = try configuration.render(usesSymmetryReduction: false)
        let expected = "CHECK_DEADLOCK FALSE\nINIT Start\r\nNEXT Move\n\n\\* keep  spacing\n"
            + "CONSTANT Alias = NEXT\nCONSTANT Nat <- [ZSequences]Bound\nINVARIANT Safe\n"
        #expect(rendered.utf8.elementsEqual(expected.utf8))
        let parsed = TLCParser.Parser.parse(source: rendered)
        #expect(parsed.diagnostics.isEmpty)
        #expect(parsed.directives.map(\.directiveKind) == [.checkDeadlock, .initial, .next, .constant, .constant, .invariant])
        #expect(parsed.directives[3].bindings.first?.value.literal?.text == "NEXT")
        #expect(parsed.directives[4].bindings.first?.module?.text == "ZSequences")
    }
}
