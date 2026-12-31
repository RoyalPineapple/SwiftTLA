import SwiftTLAExport
import SwiftTLACompilerSupport
import SwiftParser
import SwiftSyntax
import SwiftSyntaxBuilder
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler
import Testing
@testable import SwiftTLA

@Suite struct NativeTypeDiagnosticTests {
    @Test("Conversion planning retains successful components of a rejected composite")
    func conversionComponentsAreRecordedTogether() throws {
        let types = try CompiledTypeContext(enums: .init(), formalNames: [:])
        let finite = CompiledValueType.finite([.integer(1)])
        let source = CompiledValueType.tuple([.set(.bool), .set(finite)])
        let target = CompiledValueType.tuple([.set(.int), .set(.int)])
        var checks: [ResolvedProjectionPair: ResolvedReadProjection] = [:]
        #expect(!types.canProjectRead(source, to: target, checks: &checks))
        #expect(checks[.init(source: .bool, target: .int)] == .rejected)
        #expect(checks[.init(source: finite, target: .int)] == .standard)
        #expect(checks[.init(source: .set(finite), target: .set(.int))] == .standard)
        let firstPass = checks
        #expect(!types.canProjectRead(source, to: target, checks: &checks))
        #expect(checks == firstPass)
    }

    @Test("Source type syntax preserves nested collections and module qualification")
    func sourceTypeSyntaxUsesSwiftGrammar() throws {
        let resolver = SourceTypeResolver(metadata: .init())
        #expect(try resolver.resolve("Set < [String: Array < Int >] >") == .set(.dictionary(.string, .array(.int))))
        #expect(try resolver.resolve("Swift.Array<Swift.Int>") == .array(.int))
        #expect(try resolver.resolve("SwiftTLA.SetExpr<Swift.Int>") == .set(.int))
        let type: TypeSyntax = "Set<[String: Array<Int>]>"
        let spelling = try #require(ParserSession.sourceTypeSpelling(type))
        #expect(try resolver.resolve(spelling) == .set(.dictionary(.string, .array(.int))))
        let absent = CompiledValueType.finite([.constant("None")])
        #expect(try resolver.resolve("Int?") == .oneOf(absent, .int))
        #expect(try resolver.resolve("Swift.Bool?") == .oneOf(absent, .bool))
        #expect(throws: CompilationDiagnostic.self) { try resolver.resolve("String?") }
        #expect(throws: CompilationDiagnostic.self) { try resolver.resolve("Int??") }
        #expect(throws: CompilationDiagnostic.self) { try resolver.resolve("(Int, Bool)") }
        #expect(throws: CompilationDiagnostic.self) { try resolver.resolve("Set<Int") }
        #expect(throws: CompilationDiagnostic.self) { try resolver.resolve("[Int: Bool: String]") }
    }

    @Test("Unregistered nominal types fail at their source reference")
    func unregisteredNominalTypeIsLocated() throws {
        let source = Parser.parse(source: "struct Model { let value: MissingType }")
        let model = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let field = try #require(model.memberBlock.members.first?.decl.as(VariableDeclSyntax.self))
        let type = try #require(field.bindings.first?.typeAnnotation?.type)
        do {
            _ = try SourceTypeResolver().resolve(type)
            Issue.record("An unregistered nominal type must fail before Swift emission")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.sourceOffset == type.positionAfterSkippingLeadingTrivia.utf8Offset)
            #expect(diagnostic.actual.contains("`MissingType` is not declared inside this model"))
        }
    }

    @Test("Generic type syntax requires a supported constructor and the declared arity", arguments: [
        "Set", "SetExpr<Int, Bool>", "Array<Int, Bool>", "Swift.Dictionary<Int>",
        "Function<Int>", "PartialFunction<Int>", "Pair<Int>", "Record<Int, Bool>",
        "Other.Record<Int>", "OneOf<Int>", "ZeroBasedSequence<Int, Bool>", "Int<Bool>"
    ])
    func typeConstructorRequiresItsDeclaredArity(_ source: String) throws {
        let resolver = SourceTypeResolver()
        do {
            _ = try resolver.resolve(source)
            Issue.record("An invalid type constructor must not become a nominal type")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path.hasPrefix("nativeMachine.types."))
            #expect(diagnostic.actual.contains("generic arguments"))
        }
    }

    @Test("Local nominal declarations take precedence over unqualified constructors")
    func localTypeNamesTakePrecedence() throws {
        let resolver = SourceTypeResolver(metadata: .init(
            enums: [.init(typeName: "Set", cases: [(name: "one", value: .int(1))])]
        ))
        #expect(try resolver.resolve("Set") == .named("Set"))
        #expect(try resolver.resolve("Swift.Set<Int>") == .set(.int))
        #expect(throws: CompilationDiagnostic.self) { try resolver.resolve("Set<Int>") }
    }

    @Test("Typed references preserve their parsed qualification and generic arguments")
    func typedReferencePreservesSourceSyntax() throws {
        let expression: ExprSyntax = "SwiftTLA.OneOf < Int, SetExpr < String > >"
        let reference = try #require(ParserSession().typedFacadeType(expression))
        #expect(reference.name == "OneOf")
        #expect(reference.renderedSourceName == expression.trimmedDescription)
        #expect(reference.terminalArgumentName(at: 1) == "SetExpr")
    }

    @Test("Escaped alias declarations resolve through source metadata")
    func escapedAliasDeclarations() throws {
        let source = Parser.parse(source: """
        @TLAModel
        struct Model {
            typealias `Count` = Int
            typealias Counts = [Count]
            typealias `repeat` = Counts
            private(set) var outer: Count = 0
            private(set) var inner: Count = 1
            @Action mutating func stay() throws { try #when(true) }
        }
        """)
        let model = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let metadata = try SourceDeclarationTypes.metadata(in: model.memberBlock.members, enums: [])
        let resolver = SourceTypeResolver(metadata: metadata)
        #expect(try resolver.resolve("Count") == .int)
        #expect(try resolver.resolve("`Count`") == .int)
        #expect(try resolver.resolve("`repeat`") == .array(.int))
        _ = try ModelSourceCompiler.parseForExpansion(model).model
        let exported = try checkedModel(source: source.description, declaration: "Model").exported()
        #expect(exported.tla.contains("outer = 0"))
        #expect(exported.tla.contains("inner = 1"))
    }

    @Test("Source aliases preserve nested record field types")
    func declaredAliasesPreserveFieldTypes() throws {
        let metadata = try swiftRecordMetadata("""
            typealias Count = Int
            typealias Counts = [Count]
            struct Counters { let values: Counts }
            typealias Schema = Counters
            """)
        let resolver = SourceTypeResolver(metadata: metadata)
        #expect(try resolver.resolve("Counts") == .array(.int))
        #expect(try resolver.resolve("/* selected count */ Count") == .int)
        #expect(try resolver.resolve("`Count`") == .int)
        #expect(try resolver.resolve("Array<`Count`>") == .array(.int))
        #expect(try resolver.resolve("Counters") == .nominalRecord("Model.Counters", [
            .init(name: "values", type: .array(.int))
        ]))
        #expect(try resolver.resolve("Schema") == resolver.resolve("Counters"))
        #expect(try resolver.resolve(" [Count] ") == .array(.int))
        let nested = CompiledValueType.dictionary(.string, .set(.array(.int)))
        #expect(try resolver.resolve("[String: Set<Counts>]") == nested)
        #expect(try resolver.resolve("Dictionary<Swift.String, Set<Array<Count>>>") == nested)
        #expect(try resolver.formalShape(for: "Schema") == .record([
            .init(name: "values", shape: .sequence(.integer))
        ]))
    }

    @Test("Escaped nominal references retain their declared type identity")
    func escapedNominalReferences() throws {
        let record = try swiftRecordMetadata("struct Fields { let value: Int }")
        let resolver = SourceTypeResolver(metadata: .init(
            structs: record.structs,
            enums: [.init(typeName: "Node", cases: [(name: "one", value: .int(1))], isFiniteDomain: true)]
        ))
        #expect(try resolver.resolve("`Node`") == resolver.resolve("Node"))
        #expect(try resolver.formalShape(for: "`Node`") == resolver.formalShape(for: "Node"))
        #expect(try resolver.resolve("`Fields`") == resolver.resolve("Fields"))
        #expect(try resolver.resolve("OneOf<`Node`, Set<Int>>") == resolver.resolve("OneOf<Node, Set<Int>>"))
        let ambiguous = SourceTypeResolver(metadata: .init(enums: [.init(typeName: "Node"), .init(typeName: "`Node`")]))
        #expect(throws: CompilationDiagnostic.self) { try ambiguous.resolve("Node") }
    }

    @Test("One source resolution preserves execution types and checked-view restrictions")
    func executionTypesRetainViewContracts() throws {
        let resolver = SourceTypeResolver(metadata: .init(
            enums: [.init(typeName: "Node", cases: [(name: "one", value: .int(1))], isFiniteDomain: true)]
        ))
        let function = CompiledValueType.dictionary(.named("Node"), .bool)
        #expect(try !resolver.formalShape(for: "Function<Node, Bool>").isSupported)
        #expect(try resolver.resolve("Function<Node, Bool>") == function)
        #expect(try resolver.resolve("PartialFunction<Node, Bool>") == function)
        #expect(try resolver.formalShape(for: "PartialFunction<Node, Bool>") == .function(
            key: .finite(typeName: "Node", values: [.int(1)]), value: .boolean))
        #expect(try resolver.resolve("[Function<Node, Bool>]") == .array(function))
        #expect(try !resolver.formalShape(for: "[Function<Node, Bool>]").isSupported)
        #expect(try resolver.formalShape(for: "OneOf<Node, Set<Int>>") == .union(
            .finite(typeName: "Node", values: [.int(1)]), .set(.integer)))
    }

    @Test("Alias and record cycles are rejected without poisoning resolved types")
    func recursiveDeclarationsAreRejected() throws {
        let metadata = try swiftRecordMetadata("""
            typealias Count = Int
            typealias First = `Second`
            typealias Second = /* cycle */ First
            struct Node { let next: Node }
            """)
        let resolver = SourceTypeResolver(metadata: metadata)
        #expect(try resolver.resolve("Count") == .int)
        do {
            _ = try resolver.resolve("First")
            Issue.record("A cyclic alias must fail at its source reference")
        } catch let diagnostic as CompilationDiagnostic {
            let cycle = try #require(metadata.aliases["Second"])
            #expect(diagnostic.path == "nativeMachine.aliases.First")
            #expect(diagnostic.sourceOffset == cycle.positionAfterSkippingLeadingTrivia.utf8Offset)
        }
        #expect(throws: CompilationDiagnostic.self) { try resolver.resolve("Node") }
        #expect(try resolver.resolve("Count") == .int)
    }
}
