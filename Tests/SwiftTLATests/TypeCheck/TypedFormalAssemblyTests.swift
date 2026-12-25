import Foundation
import SwiftTLAExport
import enum SwiftTLAGateCore.Gate
import Testing
import TLAPlusParser
import TLAPlusSyntax
@testable import SwiftTLA
import UpstreamParity

struct TypedFormalAssemblyTests {
    @Test("An instance retains ordered targets and their substitution trees")
    func instanceSubstitutionsRemainAttachedToTheirTargets() throws {
        let first = TLA.ifThenElse(.name(TLAName("ChooseFirst")!), .int(1), .int(2))
        let second = TLA.name(TLAName("Limit")!)
        func module(_ lhs: TLA, _ rhs: TLA) -> TLAModule {
            TLAModule(name: TLAName("Host")!, extending: [TLAName("Naturals")!], [
                .instance(TLAName("Copy")!, of: TLAName("Target")!, with: [
                    (TLAName("Source")!, lhs), (TLAName("Maximum")!, rhs)
                ])
            ])
        }
        let appended = module(first, second)
        let copy = try #require(appended.syntax.units.first?.as(ModuleDefinitionDeclSyntax.self))
        let substitutions = try #require(copy.instantiation.withClause?.substitutions)
        #expect(substitutions.map(\.target.text) == ["Source", "Maximum"])
        let conditional = try #require(substitutions.first?.replacement.as(ParenExprSyntax.self))
        #expect(conditional.expression.is(IfExprSyntax.self))
        #expect(substitutions.map(\.replacement.trimmedDescription) == ["(IF ChooseFirst THEN 1 ELSE 2)", "Limit"])
        let base = TLAModule(name: TLAName("Host")!, extending: [TLAName("Naturals")!], [])
        #expect(appended.text == module(first, second).text)
        #expect(appended.text != module(second, first).text)
        #expect(base.syntax.units.isEmpty)
        #expect(appended.text == """
            ---- MODULE Host ----
            EXTENDS Naturals

            Copy == INSTANCE Target WITH Source <- (IF ChooseFirst THEN 1 ELSE 2), Maximum <- Limit
            ====

            """)
    }

    @Test("Typed declarations and comment trivia retain blank lines up to the terminator")
    func moduleTriviaRetainsSectionBoundaries() throws {
        var source = TLAModule(name: TLAName("ModuleTrivia")!, extending: [TLAName("TLC")!], [
            .define(TLAName("Ready")!, as: .bool(true))
        ]).syntax
        let first = source.units.startIndex
        source.units[first].leadingTrivia = [.newlines(1), .lineComment("\\* before Ready"), .newlines(2)]
        source.moduleEnd.leadingTrivia = [.newlines(1), .lineComment("\\* after Ready"), .newlines(1)]
        #expect(source.description == """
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
        let module = TLAModule(name: TLAName("Host")!, extending: [TLAName("Naturals")!, TLAName("TLC")!], [])
        let frame = Parser.parse(source: module.text).module
        #expect(frame.header.name.text == "Host")
        #expect(frame.extendsClause?.modules.map(\.name.text) == ["Naturals", "TLC"])
        #expect(module.text == "---- MODULE Host ----\nEXTENDS Naturals, TLC\n====\n")

        let declarations = TLAModule(name: TLAName("Host")!, extending: [], [
            .constants([TLAName("Limit")!, TLAName("Start")!]),
            .variables([TLAName("saved")!, TLAName("current")!])
        ])
        let constants = try #require(declarations.syntax.units.first?.as(ConstantDeclSyntax.self))
        let variables = try #require(declarations.syntax.units.last?.as(VariableDeclSyntax.self))
        #expect(constants.trimmedDescription == "CONSTANTS Limit, Start")
        #expect(variables.trimmedDescription == "VARIABLES saved, current")
    }

    @Test("Contextual module names stay typed in headers, EXTENDS and INSTANCE targets",
          arguments: ["WF_", "SF_", "DOMAIN", "MODULE", "WITH", "BOOLEAN"])
    func keepsContextualModuleNamesTyped(name: String) throws {
        let source = """
            @TLAName("\(name)") @TLAModel struct Example {
                private(set) var value = 0
                @Action mutating func stay() { value = 0 }
            }
            """
        let exported = try checkedModel(source: source, declaration: "Example").exported()
        let module = exported.identifiers.module
        #expect(Gate.validModuleName(name))
        #expect(module.text == name)
        let parsedModule = Parser.parse(source: exported.tla)
        #expect(!parsedModule.hasError && parsedModule.module.header.name.text == name)
        let host = TLAModule(name: TLAName("Host")!, extending: [TLAName("Naturals")!, module], [
            .instance(TLAName("Copy")!, of: module, with: [(TLAName("Input")!, .name(TLAName("Limit")!))])
        ])
        let copy = try #require(host.syntax.units.first?.as(ModuleDefinitionDeclSyntax.self))
        #expect(copy.instantiation.moduleName.text == name)
        #expect(copy.instantiation.withClause?.substitutions.map(\.target.text) == ["Input"])
        #expect(host.text == "---- MODULE Host ----\nEXTENDS Naturals, \(name)\n\nCopy == INSTANCE \(name) WITH Input <- Limit\n====\n")
        // SANY reads `DOMAIN Copy ==` as a prefix operator definition, as TLAPlusSyntax does.
        guard name != "DOMAIN" else { return }
        let parsedHost = Parser.parse(source: host.text)
        #expect(!parsedHost.hasError)
        #expect(parsedHost.module.extendsClause?.modules.last?.name.text == name)
    }

    @Test("Module spellings outside ModuleNameSyntax retain their exact boundary text",
          arguments: ["WF_entry", "SF_Library", "External-Name"])
    func retainsOpaqueModuleSpelling(name: String) throws {
        #expect(!Gate.validModuleName(name))
        let source = "@TLAName(\"\(name)\") @TLAModel struct Invalid { private(set) var value = 0 }"
        let result = Gate.check(source: source, file: "Invalid.swift")
        #expect(result.models.isEmpty)
        #expect(!result.diagnostics.isEmpty)
        let external = TLAModuleBundle.external(root: .init(name: "External", tla:
            "---- MODULE External ----\nEXTENDS Naturals, \(name)\nCopy == INSTANCE \(name) WITH Input <- Limit\n====\n"),
            imports: [.init(name: name, tla: "---- MODULE \(name) ----\n====\n")])
        let updated = external.replacingConfiguration("CHECK_DEADLOCK FALSE")
        #expect(updated.root.tla.utf8.elementsEqual(external.root.tla.utf8))
        #expect(updated.imports == external.imports)
    }

    @Test("Contextual module spellings do not become ordinary declaration or substitution names")
    func keepsModuleNamesOutOfOrdinaryIdentifierPositions() {
        #expect(Gate.validModuleName("DOMAIN"))
        #expect(TLAName("DOMAIN") == nil)
    }

    @Test("A substitution spelling with trailing trivia is not one expression")
    func rejectsOpaqueSubstitutionTrivia() {
        #expect(throws: TLASyntaxAssemblyError.self) { try TLAExpressionSource.parsed("1 \\* keep  spacing") }
    }

    @Test("External CFG directives retain trivia between typed directives")
    func mergesReferenceDirectivesWithGeneratedSelection() throws {
        let bindings = "CONSTANT Alias = NEXT\nCONSTANT Nat <- [ZSequences]Bound"
        let rendered = try ExportedConfiguration.reference(declarations: "INIT Start\r\nNEXT Move\n\n\\* keep  spacing\n" + bindings,
            checkDeadlock: false, invariants: ["Safe"], properties: [])
        let expected = "CHECK_DEADLOCK FALSE\nINIT Start\r\nNEXT Move\n\n\\* keep  spacing\n"
            + "CONSTANT Alias = NEXT\nCONSTANT Nat <- [ZSequences]Bound\nINVARIANT Safe\n"
        #expect(rendered.utf8.elementsEqual(expected.utf8))
        let parsed = Parser.parseConfigFile(source: rendered)
        #expect(!parsed.hasError)
        #expect(parsed.directives.map { $0.firstToken(viewMode: .sourceAccurate)?.text }
            == ["CHECK_DEADLOCK", "INIT", "NEXT", "CONSTANT", "CONSTANT", "INVARIANT"])
    }
}
