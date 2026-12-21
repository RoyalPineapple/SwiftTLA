import Foundation
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftTLA
import SwiftTLACompilerSupport
import SwiftTLACompiler
import SwiftTLAModelExpansion
import Testing

struct AuthoredSourceParsingTests {
    private struct PublicModelHost: ModelExpansion {
        static var linked: [any TLALinked.Type] { standardLinkedDeclarations }
    }

    @Test func nestedValuesDoNotCompileTheEnclosingMachine() throws {
        struct IsolatedHost: ModelExpansion {
            static var linked: [any TLALinked.Type] {
                Issue.record("A nested value requested compilation of its enclosing model.")
                return []
            }
        }
        let file = Parser.parse(source: """
            @TLAModel struct Model {
                enum Phase: String, CaseIterable, Sendable { case ready }
                enum Message: Hashable, Sendable { case changed(Phase) }
                private(set) var received: Message = .changed(.ready)
                @Action mutating func receive() { received = .changed(.ready) }
            }
            """)
        let declaration = try #require(file.statements.first?.item.as(StructDeclSyntax.self))
        let attribute = try #require(declaration.attributes.first?.as(AttributeSyntax.self))
        let context = BasicMacroExpansionContext()
        let attributes = try declaration.memberBlock.members.flatMap { member in
            try IsolatedHost.expansion(of: attribute, attachedTo: declaration,
                providingAttributesFor: member.decl, in: context)
        }
        #expect(attributes.map(\.trimmedDescription) == ["@_TLAFiniteEnum", "@_TLAVariantValue"])
        #expect(context.diagnostics.isEmpty)
    }

    private static let sourcePath =
        "Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/NestedConditionals.swift"

    @Test("The disk compiler retains every condition and the final authored update")
    func retainsNestedAssignments() throws {
        let path = packageRoot().appendingPathComponent(Self.sourcePath)
        let model = try CompiledModel(contentsOf: path, declarationNamed: "NestedConditionals")
        let algorithm = try #require(model.parsedSpecification.sourceAlgorithms.first)
        let component = try #require(algorithm.model.components.first)
        guard case .step(let step) = component else {
            Issue.record("Expected the advance step")
            return
        }
        try #require(step.label.name == "advance")
        try #require(step.statements.count == 2 && step.statements.last == .stop)
        var nested = Array(step.statements.prefix(1))
        for _ in 1...18 {
            try #require(nested.count == 1)
            guard case .ifElse(_, let body, let otherwise) = nested[0] else {
                Issue.record("An authored conditional disappeared")
                return
            }
            #expect(otherwise.isEmpty)
            nested = body
        }
        #expect(nested == [.set(target: .root("value"), value: .int(42))])
        #expect(try model.render().actions.contains { $0.sourceName == "advance" })
    }

    @Test("Source model lookup requires exactly one matching top-level declaration")
    func requiresUniqueSourceModelDeclaration() throws {
        let path = packageRoot().appendingPathComponent(Self.sourcePath)
        let source = try String(contentsOf: path, encoding: .utf8)
        let name = "NestedConditionals"
        let model = try CompiledModel(source: source, declarationNamed: name)
        #expect(try model.render().actions.contains { $0.sourceName == "advance" })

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
            var spec: Int = 0
            @TLAName("Tick") @Action mutating func tick() { spec += 1 }
        }
        """
        #expect(try CompiledModel(source: plain, declarationNamed: "Counter").render()
            .actions.contains { $0.sourceName == "Tick" })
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
        let members = try PublicModelHost.expansion(of: attribute, providingMembersOf: declaration,
            conformingTo: [protocolName], in: context)
        let attributes = try PublicModelHost.expansion(of: attribute, attachedTo: declaration,
            providingAttributesFor: state, in: context)
        let extensions = try PublicModelHost.expansion(of: attribute, attachedTo: declaration,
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
        let members = try PublicModelHost.expansion(of: attribute, providingMembersOf: declaration,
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
