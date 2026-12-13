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

    @Test("Ordinary module and declaration-list names reach the typed constructors")
    func keepsOrdinaryNamesTyped() throws {
        let module = TLAModuleSource(name: "Host", extends: ["Naturals", "TLC"], body: [])
        let frame = try #require(module.frameSyntax)
        #expect(frame.name.text == "Host")
        #expect(frame.extendsDeclaration?.names.map(\.text) == ["Naturals", "TLC"])
        #expect(module.text == "---- MODULE Host ----\nEXTENDS Naturals, TLC\n====\n")

        let constants = TLAModuleSource.nameSection(.constants, ["Limit", "Start"])
        let variables = TLAModuleSource.nameSection(.variables, ["saved", "current"])
        guard case .syntax(let constantList) = constants, case .constants(_)? = constantList.first,
              case .syntax(let variableList) = variables, case .variables(_)? = variableList.first else {
            Issue.record("Expected typed constant and variable declarations")
            return
        }
        #expect(constants.text == "CONSTANTS Limit, Start")
        #expect(variables.text == "VARIABLES saved, current")
    }

    @Test("Module spellings outside IdentifierSyntax retain their exact boundary text",
          arguments: ["WF_", "SF_", "WF_entry", "SF_Library", "External-Name"])
    func retainsOpaqueModuleSpelling(name: String) throws {
        let module = TLAModuleSource(name: name, extends: [], body: [])
        #expect(module.frameSyntax == nil)
        #expect(module.text == "---- MODULE \(name) ----\n====\n")

        let imports = TLAModuleSource.nameSection(.imports, ["Naturals", name])
        guard case .rendered = imports else {
            Issue.record("Expected an opaque name list")
            return
        }
        #expect(imports.text == "EXTENDS Naturals, \(name)")
        let instance = try TLAModuleSource.Section.instance("Copy", of: name, bindings: [("Input", .reference("Limit"))])
        #expect(instance.text == "Copy == INSTANCE \(name) WITH Input <- Limit")
    }

    @Test("An external substitution retains trailing trivia that does not belong to an expression node")
    func retainsOpaqueSubstitutionTrivia() throws {
        let external = "1 \\* keep  spacing"
        let instance = try TLAModuleSource.Section.instance("Copy", of: "Target", bindings: [("Input", .text(external))])
        guard case .rendered = instance else {
            Issue.record("Expected the verbatim operand boundary")
            return
        }
        #expect(instance.text == "Copy == INSTANCE Target WITH Input <- " + external)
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
