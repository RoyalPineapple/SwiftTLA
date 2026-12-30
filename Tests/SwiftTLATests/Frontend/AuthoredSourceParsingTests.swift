import Foundation
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLACompilerSupport
import SwiftTLACompiler
import SwiftTLAModelExpansion
import Testing

struct AuthoredSourceParsingTests {
    @Test func nestedValuesDoNotCompileTheEnclosingMachine() throws {
        // The enclosing action is deliberately illegal. Only expanding the
        // full model should diagnose its late guard.
        let file = Parser.parse(source: """
            @TLAModel struct Model {
                enum Phase: String, CaseIterable, Sendable { case ready }
                enum Message: Hashable, Sendable { case changed(Phase) }
                private(set) var received: Message = .changed(.ready)
                @Action mutating func receive() throws {
                    received = .changed(.ready)
                    try #when(false)
                }
            }
            """)
        let declaration = try #require(file.statements.first?.item.as(StructDeclSyntax.self))
        let attribute = try #require(declaration.attributes.first?.as(AttributeSyntax.self))
        let context = BasicMacroExpansionContext()
        let attributes = try declaration.memberBlock.members.map { member in
            try MacroExpansionHost.ModelMacro.expansion(of: attribute, attachedTo: declaration,
                providingAttributesFor: member.decl, in: context).map(\.trimmedDescription)
        }
        #expect(attributes == [["@_TLAFiniteEnum"], ["@_TLAVariantValue"], ["@_TLAStateField"], ["@_TLAAttempt"]])
        #expect(context.diagnostics.isEmpty)

        _ = try MacroExpansionHost.ModelMacro.expansion(of: attribute, providingMembersOf: declaration,
            conformingTo: [], in: context)
        #expect(context.diagnostics.contains { $0.message.contains("before the first assignment") },
                "\(context.diagnostics)")
    }

    private static let sourcePath =
        "Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/NestedConditionals.swift"

    @Test("The disk compiler retains every condition and the final authored update")
    func retainsNestedAssignments() throws {
        let path = packageRoot().appendingPathComponent(Self.sourcePath)
        let model = try CompiledModel(contentsOf: path, declarationNamed: "NestedConditionals")
        _ = try model.nativeMembers()
        let source = try String(contentsOf: path, encoding: .utf8)
        let checked = try checkedModel(source: source, declaration: "NestedConditionals", file: path.path)
        let process = try #require(checked.processes.first)
        let step = try #require(checked.actions.first)
        try #require(step.name.swift == "advance")
        guard step.body.count == 3, case .when = step.body[0],
              case .assign(process.position, let destination, _) = step.body[2],
              case .enumCase(process.steps.count, _) = destination.kind else {
            Issue.record("Expected advance to finish after its conditional")
            return
        }
        var nested = [step.body[1]]
        for depth in 1...18 {
            try #require(nested.count == 1)
            guard case .branch(let test, let body, let otherwise, _) = nested[0] else {
                Issue.record("An authored conditional disappeared")
                return
            }
            #expect(test.children.contains { $0.kind == .int(depth) })
            #expect(otherwise.isEmpty)
            nested = body
        }
        guard nested.count == 1, case .assign(let field, let value, _) = nested[0] else {
            Issue.record("Missing the innermost assignment")
            return
        }
        #expect(checked.fields[field.index].name.swift == "value")
        #expect(value.kind == .int(42))
        #expect(try checked.exported().identifiers.actions.values.contains("advance"))
    }

    @Test("Source model lookup requires exactly one matching top-level declaration")
    func requiresUniqueSourceModelDeclaration() throws {
        let path = packageRoot().appendingPathComponent(Self.sourcePath)
        let source = try String(contentsOf: path, encoding: .utf8)
        let name = "NestedConditionals"
        _ = try CompiledModel(source: source, declarationNamed: name)
        let checked = try checkedModel(source: source, declaration: name)
        #expect(try checked.exported().identifiers.actions.values.contains("advance"))

        for (input, requested, count) in [
            (source, "MissingModel", 0),
            (source + "\n" + source, name, 2)
        ] {
            do {
                _ = try CompiledModel(source: input, declarationNamed: requested)
                Issue.record("Source model lookup accepted \(count) matches for \(requested)")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.code == .unknownReference)
                #expect(diagnostic.stage == .binding)
                #expect(diagnostic.path == requested)
                #expect(diagnostic.actual == "found \(count) matching declarations")
                #expect(diagnostic.nextSafeAction == "Supply the model's source and Swift declaration name.")
            }
        }
    }

    @Test("A state named spec is allowed")
    func allowsStateNamedSpec() throws {
        let plain = """
        @TLAModel
        struct Counter {
            private(set) var spec: Int = 0
            @TLAName("Tick") @Action mutating func tick() { spec += 1 }
        }
        """
        let step = try CheckedTurn(source: plain, declaration: "Counter")
        #expect(try step.action("tick") == "Tick")
    }

    @Test("The action payload role refuses a struct through every public macro callback",
          arguments: ["_TLAActionPayloads", "SwiftTLAMacros._TLAActionPayloads"])
    func payloadRoleRejectsStruct(attributeName: String) throws {
        let source = """
        @\(attributeName)
        struct Retired {
            struct State { var count = 0 }
            enum Action: String, CaseIterable { case tick }
        }
        """
        let declaration = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        let attribute = try #require(declaration.attributes.first?.as(AttributeSyntax.self))
        let state = try #require(declaration.memberBlock.members.first?.decl.as(StructDeclSyntax.self))
        let type = IdentifierTypeSyntax(name: .identifier("Retired"))
        let protocolName = TypeSyntax(IdentifierTypeSyntax(name: .identifier("ModelDefinition")))
        let context = BasicMacroExpansionContext()
        let members = try MacroExpansionHost.ModelMacro.expansion(of: attribute, providingMembersOf: declaration,
            conformingTo: [protocolName], in: context)
        let attributes = try MacroExpansionHost.ModelMacro.expansion(of: attribute, attachedTo: declaration,
            providingAttributesFor: state, in: context)
        let extensions = try MacroExpansionHost.ModelMacro.expansion(of: attribute, attachedTo: declaration,
            providingExtensionsOf: type, conformingTo: [protocolName], in: context)
        #expect(members.isEmpty)
        #expect(attributes.isEmpty)
        #expect(extensions.isEmpty)
        #expect(context.diagnostics.count == 1)
        #expect(context.diagnostics.first?.message.contains("@_TLAActionPayloads requires an enum.") == true)
    }

    @Test("The payload role still expands on a qualified action enum")
    func expandsQualifiedActionPayloadRole() throws {
        let source = """
        @SwiftTLAMacros._TLAActionPayloads(implicitTerminal: "Terminating")
        enum Action: String, CaseIterable, Sendable { case tick }
        """
        let declaration = try #require(Parser.parse(source: source).statements.first?.item.as(EnumDeclSyntax.self))
        let attribute = try #require(declaration.attributes.first?.as(AttributeSyntax.self))
        let context = BasicMacroExpansionContext()
        let members = try MacroExpansionHost.ModelMacro.expansion(of: attribute, providingMembersOf: declaration,
            conformingTo: [], in: context)
        #expect(context.diagnostics.isEmpty)
        #expect(members.contains { $0.as(EnumCaseDeclSyntax.self)?.elements.first?.name.text == "Terminating" })
    }

    @Test("Source beyond the parser policy is diagnosed before finding a model declaration")
    func reportsSourceNestingLimit() throws {
        let source = "let placeholder = " + String(repeating: "(", count: 300) + "0"
            + String(repeating: ")", count: 300) + "\nenum Deep {}"
        do {
            _ = try CompiledModel(source: source, declarationNamed: "Deep")
            Issue.record("The over-limit Swift source was accepted")
        } catch {
            #expect(String(describing: error).contains("Swift source nesting limit of 256"), "\(error)")
        }
    }

    @Test("Resolved type spelling retains twenty-four levels of nested array shape")
    func resolvesNestedTypeSpelling() throws {
        var resolved = try SourceTypeResolver().resolve(String(repeating: "[", count: 24) + "Int"
            + String(repeating: "]", count: 24))
        for _ in 0..<24 {
            guard case .array(let element) = resolved else {
                Issue.record("Lost an authored array wrapper")
                return
            }
            resolved = element
        }
        #expect(resolved == .int)
    }

    @Test("Primitive array spellings preserve syntax, parser fallback and the nesting limit")
    func preservesArraySpelling() throws {
        for spelling in ["[[Bool]]", "[String]", "[[Int]]", "[[Int: Bool]]", "[ Int ]"] {
            #expect(try AuthoredSwiftSource.parseType(spelling).description == spelling)
        }
        #expect(throws: AuthoredSwiftSource.Error.self) { try AuthoredSwiftSource.parseType("[[Int]") }
        let depth = AuthoredSwiftSource.maximumNestingLevel + 1
        let overLimit = String(repeating: "[", count: depth) + "Int" + String(repeating: "]", count: depth)
        #expect(throws: AuthoredSwiftSource.Error.self) { try AuthoredSwiftSource.parseType(overLimit) }
    }

    @Test("An attached declaration recovered by SwiftParser cannot reach lowering")
    func rejectsRecoveredDeclaration() throws {
        var parser = Parser("""
        @TLAModel
        struct Recovered {
            private(set) var value = 0
            @Action mutating func advance() { value = (8 }
        }
        """, maximumNestingLevel: 256)
        let file = SourceFileSyntax.parse(from: &parser)
        let declaration = try #require(file.statements.first?.item.as(StructDeclSyntax.self))
        try #require(declaration.hasError)
        do {
            _ = try CompiledModel(declaration: declaration)
            Issue.record("The compiler accepted the recovered assignment")
        } catch {
            #expect(String(describing: error).contains("malformed Swift source"), "\(error)")
        }
    }
}
