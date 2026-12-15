import Testing
import TLAPlusParser
import TLAPlusSyntax
@testable import SwiftTLA
@testable import SwiftTLACompiler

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
              let copy = declarations.first?.as(ModuleDefinitionDeclSyntax.self),
              let substitutions = copy.instantiation.withClause?.substitutions else {
            Issue.record("Expected a typed instance containing both operands")
            return
        }
        #expect(substitutions.map(\.target.text) == ["Source", "Maximum"])
        #expect(substitutions[substitutions.startIndex].replacement.is(IfExprSyntax.self))
        #expect(substitutions.map(\.replacement.trimmedDescription) == [legacy, "Limit"])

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
        let source = TLAModuleSource(name: "ModuleTrivia", extends: ["TLC"],
            sections: [.trivia("\\* before Ready"), .blank,
                .declaration("Ready == TRUE"), .trivia("\\* after Ready")])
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
        let frame = Parser.parse(source: module.text).module
        #expect(frame.header.name.text == "Host")
        #expect(frame.extendsClause?.modules.map(\.name.text) == ["Naturals", "TLC"])
        #expect(module.text == "---- MODULE Host ----\nEXTENDS Naturals, TLC\n====\n")

        let constants = TLAModuleSource.nameSection(.constants, ["Limit", "Start"])
        let variables = TLAModuleSource.nameSection(.variables, ["saved", "current"])
        guard case .syntax(let constantList) = constants, constantList.first?.is(ConstantDeclSyntax.self) == true,
              case .syntax(let variableList) = variables, variableList.first?.is(VariableDeclSyntax.self) == true else {
            Issue.record("Expected typed constant and variable declarations")
            return
        }
        #expect(constants.text == "CONSTANTS Limit, Start")
        #expect(variables.text == "VARIABLES saved, current")
    }

    @Test("Contextual module names stay typed in headers, EXTENDS and INSTANCE targets",
          arguments: ["WF_", "SF_", "DOMAIN", "MODULE", "WITH", "BOOLEAN"])
    func keepsContextualModuleNamesTyped(name: String) throws {
        let module = TLAModuleSource(name: name, extends: [], body: [])
        #expect(TLAModuleSource.syntaxModuleName(name) == name)
        #expect(module.text == "---- MODULE \(name) ----\n====\n")
        let parsedModule = Parser.parse(source: module.text)
        #expect(!parsedModule.hasError && parsedModule.module.header.name.text == name)

        let instance = try TLAModuleSource.Section.instance("Copy", of: name, bindings: [("Input", .reference("Limit"))])
        guard case .syntax(let declarations) = instance, let copy = declarations.first?.as(ModuleDefinitionDeclSyntax.self) else {
            Issue.record("Expected a typed instance target for \(name)")
            return
        }
        #expect(copy.instantiation.moduleName.text == name)
        #expect(copy.instantiation.withClause?.substitutions.map(\.target.text) == ["Input"])
        let host = TLAModuleSource(name: "Host", extends: ["Naturals", name], sections: [instance])
        #expect(host.text == "---- MODULE Host ----\nEXTENDS Naturals, \(name)\nCopy == INSTANCE \(name) WITH Input <- Limit\n====\n")
        // SANY reads `DOMAIN Copy ==` as a prefix operator definition, as TLAPlusSyntax does.
        guard name != "DOMAIN" else { return }
        let parsedHost = Parser.parse(source: host.text)
        #expect(!parsedHost.hasError)
        #expect(parsedHost.module.extendsClause?.modules.last?.name.text == name)
    }

    @Test("Module spellings outside ModuleNameSyntax retain their exact boundary text",
          arguments: ["WF_entry", "SF_Library", "External-Name"])
    func retainsOpaqueModuleSpelling(name: String) throws {
        let module = TLAModuleSource(name: name, extends: [], body: [])
        #expect(TLAModuleSource.syntaxModuleName(name) == nil)
        #expect(module.text == "---- MODULE \(name) ----\n====\n")

        let imports = TLAModuleSource.nameSection(.imports, ["Naturals", name])
        guard case .rendered = imports else {
            Issue.record("Expected an opaque name list")
            return
        }
        #expect(imports.text == "EXTENDS Naturals, \(name)")
        #expect(throws: CompilationDiagnostic.self) {
            try TLAModuleSource.Section.instance("Copy", of: name, bindings: [("Input", .reference("Limit"))])
        }
        let text = "---- MODULE External ----\nCopy == INSTANCE \(name) WITH Input <- Limit\n====\n"
        let external = TLAModuleBundle.external(root: .init(name: "External", tla: text))
        #expect(external.replacingConfiguration("CHECK_DEADLOCK FALSE").root.tla.utf8.elementsEqual(text.utf8))
    }

    @Test("Contextual module spellings do not become ordinary declaration or substitution names")
    func keepsModuleNamesOutOfOrdinaryIdentifierPositions() {
        guard case .rendered = TLAModuleSource.nameSection(.constants, ["DOMAIN"]) else {
            Issue.record("Only the module target admits this spelling")
            return
        }
        #expect(throws: CompilationDiagnostic.self) {
            try TLAModuleSource.Section.instance("DOMAIN", of: "Target", bindings: [])
        }
        #expect(throws: CompilationDiagnostic.self) {
            try TLAModuleSource.Section.instance("Copy", of: "Target", bindings: [("DOMAIN", .reference("Limit"))])
        }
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
        let parsed = Parser.parseConfigFile(source: rendered)
        #expect(!parsed.hasError)
        #expect(parsed.directives.map { $0.firstToken(viewMode: .sourceAccurate)?.text }
            == ["CHECK_DEADLOCK", "INIT", "NEXT", "CONSTANT", "CONSTANT", "INVARIANT"])
    }
}
