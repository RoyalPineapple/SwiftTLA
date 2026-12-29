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
    @Test("Checked calls release their input and lexical checking scopes")
    func checkedProgramReleasesInputs() throws {
        let application = StateExpr.operatorApplication(.reference("Increment", arity: 1), [.value(.int(0))])
        let specification = TLASpec(name: "CheckedCallOwnership", variables: [], actions: [],
            invariants: [.init(name: "Result", body: .equal(application, .int(1)))],
            formalOperatorDefinitions: [
                .init(name: "Increment", parameters: [.value("value")], body: .add(.variable("value"), .int(1)))
            ])
        let compilation = try specification.compile()
        weak var previousInputs: CompiledTypeInputs?
        let checked = try { () throws -> CheckedIR in
            let inputs = try SourceTypeResolver().resolve(in: compilation)
            previousInputs = inputs
            var checker = try TypeChecker(inputs: inputs)
            return try checker.checkProgram()
        }()
        withExtendedLifetime(checked) {
            #expect(previousInputs == nil)
            #expect(checked.behavior.invariants.count == 1)
        }
    }

    @Test("Temporal predicates retain Boolean types and resolved operands", arguments: [
        TemporalCondition<StateExpr>.always(.equal(.variable("count"), .value(.int(0)))),
        .eventually(.equal(.variable("count"), .value(.int(0)))),
        .alwaysEventually(.equal(.variable("count"), .value(.int(0)))),
        .eventuallyAlways(.equal(.variable("count"), .value(.int(0)))),
        .leadsTo(.equal(.variable("count"), .value(.int(0))), .value(.bool(true)))
    ])
    func resolvedTemporalPredicates(_ property: TemporalCondition<StateExpr>) throws {
        let specification = TLASpec(name: "TemporalTypes", variables: [
            .init(name: "count", initial: .int(0))
        ], actions: [], invariants: [], temporalProperties: [.init(name: "Progress", expr: property)])
        let compilation = try specification.compile()
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let declaration = try #require(compilation.semantics.behavior.temporalProperties.first)
        let propertyDeclaration = try #require(program.behavior.temporalProperties.first { $0.id == declaration.id })
        let resolved = propertyDeclaration.expression
        var predicates: [IRExpr] = []
        _ = resolved.map { predicates.append($0.expression) }
        #expect(!predicates.isEmpty)
        for predicate in predicates {
            #expect(predicate.resultType == .bool)
        }
        let comparison = try #require(predicates.first)
        #expect(comparison.children.map(\.resultType) == [.int, .int])
        switch (property, resolved) {
        case (.always, .always), (.eventually, .eventually),
             (.alwaysEventually, .alwaysEventually), (.eventuallyAlways, .eventuallyAlways):
            #expect(predicates.count == 1)
        case (.leadsTo, .leadsTo):
            #expect(predicates.count == 2)
            #expect(predicates[1].operation == .value(.boolean(true)))
        default:
            Issue.record("Resolution changed the temporal operator")
        }
    }

    @Test("Temporal predicate type errors identify the property", arguments: [
        TemporalCondition<StateExpr>.always(.value(.int(1))),
        .eventually(.value(.int(1))),
        .alwaysEventually(.value(.int(1))),
        .eventuallyAlways(.value(.int(1))),
        .leadsTo(.value(.int(1)), .value(.bool(true))),
        .leadsTo(.value(.bool(true)), .value(.int(1)))
    ])
    func temporalPredicateDiagnostics(_ property: TemporalCondition<StateExpr>) throws {
        let specification = TLASpec(name: "InvalidTemporalType", variables: [], actions: [], invariants: [],
            temporalProperties: [.init(name: "Progress", expr: property)])
        let compilation = try specification.compile()
        do {
            _ = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
            Issue.record("A temporal predicate must be Boolean")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path.contains("temporalProperties.Progress"))
        }
    }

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

    @Test("Initializer type errors identify the owning variable", arguments: [
        VariableInitialization.value(.bool(false)),
        .expression(.value(.bool(false))),
        .memberOf(.setLiteral([.value(.bool(false))]))
    ])
    func initializerFailureIdentifiesVariable(_ initialization: VariableInitialization) throws {
        let specification = TLASpec(name: "InvalidInitializer", variables: [
            .init(name: "count", initialization: initialization, generatedSwiftType: "Int", origin: .source)
        ], actions: [], invariants: [])
        let compilation = try specification.compile()
        do {
            _ = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
            Issue.record("A Boolean initializer must not initialize an integer variable")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path.hasPrefix("nativeMachine.variables.count.initialization → "))
            #expect(diagnostic.actual.contains("Bool"))
            #expect(diagnostic.actual.contains("Int"))
        }
    }

    @Test("Empty-set action parameters require complete element types before resolution")
    func emptySetActionParameterRequiresElementType() throws {
        func specification(type: String?) -> TLASpec {
            TLASpec(name: "EmptySetActionParameter", variables: [], actions: [
                .init(name: "choose", body: .guard_(.value(.bool(true))), bindings: [
                    .init(name: "choice", values: [.set([])], generatedSwiftType: type)
                ])
            ], invariants: [])
        }
        let untyped = try specification(type: nil).compile()
        do {
            var checker = try TypeChecker(inputs: SourceTypeResolver().resolve(in: untyped))
            _ = try checker.checkProgram()
            Issue.record("An unresolved action binder must not reach program resolution")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .unresolvedGeneratedValueShape)
            #expect(diagnostic.path == "nativeMachine.bindings.choice")
        }
        let typed = try IRProgram(inputs: SourceTypeResolver().resolve(in: specification(type: "Set<Int>").compile()))
        #expect(Array(typed.bindingTypes.values) == [.set(.int)])
    }

    @Test("Later initializers cannot supply an earlier declaration's missing type")
    func laterInitializersCannotInferEarlierDeclarations() throws {
        func specification(type: String?) -> TLASpec {
            TLASpec(name: "InitializerContext", variables: [
                .init(name: "items", initialization: .value(.set([])), generatedSwiftType: type, origin: .source),
                .init(name: "containsOne", initialization: .expression(.in(.int(1), .variable("items"))),
                    generatedSwiftType: "Bool", origin: .source)
            ], actions: [], invariants: [])
        }
        do {
            _ = try IRProgram(inputs: SourceTypeResolver().resolve(in: specification(type: nil).compile()))
            Issue.record("The membership test must not infer the earlier collection's element type")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .unresolvedGeneratedValueShape)
            #expect(diagnostic.path == "nativeMachine.variables.items")
        }
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: specification(type: "Set<Int>").compile()))
        #expect(program.variableTypes[VariableID(ordinal: 0)] == .set(.int))
        #expect(program.variableTypes[VariableID(ordinal: 1)] == .bool)
    }

    @Test("Later assignments cannot supply a missing declaration type")
    func emptyInitializerRequiresLocalContext() throws {
        let action = NamedAction(name: "insert", body: .assign(.named("items"), .value(.set([.int(1)]))))
        let untyped = TLASpec(name: "MissingContext", variables: [
            .init(name: "items", initial: .set([]))
        ], actions: [action], invariants: [])
        do {
            _ = try IRProgram(inputs: SourceTypeResolver().resolve(in: untyped.compile()))
            Issue.record("An action must not infer the element type of an empty initializer")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .unresolvedGeneratedValueShape)
            #expect(diagnostic.nextSafeAction.contains("typed initializer"))
        }
        let typed = TLASpec(name: "KnownContext", variables: [
            .init(name: "items", initialization: .value(.set([])), generatedSwiftType: "Set<Int>", origin: .source)
        ], actions: [action], invariants: [])
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: typed.compile()))
        #expect(program.variableTypes.values.contains(.set(.int)))
    }

    @Test("An untyped collection comparison cannot enter a generated action")
    func untypedActionComparisonFailsCompilation() throws {
        let specification = TLASpec(name: "UntypedComparison", variables: [], actions: [
            .init(name: "compare", body: .guard_(.equal(.value(.set([])), .value(.set([])))))
        ], invariants: [])
        do {
            _ = try IRProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
            Issue.record("An unresolved set element type must not reach Swift emission")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .unresolvedGeneratedValueShape)
            #expect(diagnostic.path.contains("actions.compare"))
            #expect(diagnostic.actual.contains("value.element"))
            #expect(diagnostic.nextSafeAction.contains("typed value"))
        }
    }

    @Test("deep filter and choice predicates preserve their domains without recursive checking")
    func nestedSetPredicates() throws {
        let specification = TLASpec(name: "SetPredicates", variables: [], actions: [], invariants: [])
        let checker = try TypeChecker(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let domain = IRExpr.setLiteral([.value(.integer(1))])
        var layers: [IRExpr] = [.value(.boolean(true))]
        defer { while layers.popLast() != nil {} }
        for index in 0..<1_000 {
            let predicate = try #require(layers.last)
            let binder = BinderID(ordinal: index)
            let nested: IRExpr = index.isMultiple(of: 2)
                ? .init(operation: .equal, children: [.choose(domain, binder, predicate), .value(.integer(1))])
                : .init(operation: .equal, children: [.setFilter(domain, binder, predicate), domain])
            layers.append(nested)
        }
        var predicate = try checker.resolutionScope(try #require(layers.last), expected: .bool)
        #expect(predicate.resultType == .bool)
        var checkedLayers: [IRExpr] = []
        defer {
            checkedLayers.reverse()
            while checkedLayers.popLast() != nil {}
        }
        for _ in 0..<1_000 {
            checkedLayers.append(predicate)
            let selection = predicate.children[0]
            #expect(selection.children[0].resultType == .set(.int))
            predicate = selection.children[1]
        }
    }

    @Test("a nested union constructor needs exactly one matching alternative")
    func resolvesNestedUnionConstructor() throws {
        let specification = TLASpec(name: "UnionConstructor", variables: [], actions: [], invariants: [])
        let checker = try TypeChecker(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let inner = CompiledValueType.oneOf(.set(.int), .set(.bool))
        let outer = CompiledValueType.oneOf(.set(inner), .string)
        let integers = IRExpr.setLiteral([.value(.integer(1))])
        let checked = try checker.resolutionScope(.setLiteral([integers]), expected: outer)
        #expect(checked.resultType == outer)
        #expect(checked.computationType == .set(inner))
        #expect(checked.computation.children.first?.computationType == .set(.int))
        for value in [IRExpr.setLiteral([]), .setLiteral([.value(.string("wrong"))])] {
            #expect(throws: CompilationDiagnostic.self) {
                try checker.resolutionScope(.setLiteral([value]), expected: outer)
            }
        }
    }

    @Test("deep set operations reuse reconciled operand types", arguments: [false, true])
    func nestedSetOperations(hasExpectedType: Bool) throws {
        let specification = TLASpec(name: "SetOperations", variables: [], actions: [], invariants: [])
        let checker = try TypeChecker(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let domain = IRExpr.setLiteral([.value(.integer(1))])
        let expression = (0..<128).reduce(domain) { nested, index in
            switch index % 3 {
            case 0: .init(operation: .union, children: [nested, domain])
            case 1: .init(operation: .intersection, children: [nested, domain])
            default: .init(operation: .setDifference, children: [nested, domain])
            }
        }
        let checked = try checker.resolutionScope(expression, expected: hasExpectedType ? .set(.int) : nil)
        var operand = checked
        for _ in 0..<128 {
            #expect(operand.resultType == .set(.int))
            #expect(operand.children.count == 2)
            #expect(operand.children[1].resultType == .set(.int))
            operand = operand.children[0]
        }
        #expect(operand.resultType == .set(.int))
    }

    @Test("deep Boolean expressions retain their Boolean type")
    func longBooleanChains() throws {
        let specification = TLASpec(name: "BooleanChains", variables: [], actions: [], invariants: [])
        let checker = try TypeChecker(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let expression = (0..<1_000).reduce(IRExpr.value(.boolean(true))) { nested, index in
            switch index % 3 {
            case 0: .init(operation: .not, children: [nested])
            case 1: .init(operation: .and, children: [nested, .value(.boolean(true))])
            default: .init(operation: .or, children: [.value(.boolean(false)), nested])
            }
        }
        #expect(try checker.resolutionScope(expression, expected: .bool).resultType == .bool)
    }

    @Test("deep conditionals preserve branch types without recursive checking")
    func deepConditionals() throws {
        let specification = TLASpec(name: "ConditionalChains", variables: [], actions: [], invariants: [])
        let checker = try TypeChecker(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let expression = (0..<1_000).reduce(IRExpr.value(.integer(1))) { nested, index in
            if index.isMultiple(of: 2) {
                .ifThenElse(.value(.boolean(true)), nested, .value(.integer(0)))
            } else {
                .ifThenElse(.value(.boolean(false)), .value(.integer(0)), nested)
            }
        }
        #expect(try checker.resolutionScope(expression, expected: .int).resultType == .int)
        let invalid = IRExpr.ifThenElse(.value(.boolean(true)),
            .ifThenElse(.value(.integer(1)), .value(.integer(0)), .value(.integer(2))),
            .value(.string("later")))
        do {
            _ = try checker.type(of: invalid, expected: .int)
            Issue.record("A non-Boolean condition must be rejected first")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path.hasSuffix(" <- value <- ifThenElse <- ifThenElse"))
        }
    }

    @Test("mixed Boolean, conditional, and lexical nesting shares one checking worklist")
    func mixedExpressionNesting() throws {
        let specification = TLASpec(name: "MixedNesting", variables: [], actions: [], invariants: [])
        let checker = try TypeChecker(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let expression = (0..<1_000).reduce(IRExpr.value(.boolean(true))) { nested, index in
            switch index % 3 {
            case 0: .init(operation: .not, children: [nested])
            case 1: .ifThenElse(.value(.boolean(true)), nested, .value(.boolean(false)))
            default: .letValue(.init(ordinal: index), .value(.integer(index)), nested)
            }
        }
        #expect(try checker.resolutionScope(expression, expected: .bool).resultType == .bool)
    }

    @Test("nested quantifiers retain their domains inside collection constructors")
    func nestedQuantifierDomains() throws {
        let specification = TLASpec(name: "QuantifierNesting", variables: [], actions: [], invariants: [])
        let checker = try TypeChecker(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let domain = IRExpr.setLiteral([.value(.integer(1))])
        let predicate = (0..<1_000).reduce(IRExpr.value(.boolean(true))) { nested, index in
            let binder = BinderID(ordinal: index)
            return index.isMultiple(of: 2) ? .forAll(domain, binder, nested) : .exists(domain, binder, nested)
        }
        let binder = BinderID(ordinal: 1_000)
        let cases: [(IRExpr, CompiledValueType)] = [
            (predicate, .bool),
            (.setMap(predicate, binder, domain), .set(.bool)),
            (.functionLiteral(domain, binder, predicate), .dictionary(.int, .bool))
        ]
        for (expression, expected) in cases {
            let checked = try checker.resolutionScope(expression, expected: expected)
            #expect(checked.resultType == expected)
            var quantifier: IRExpr
            switch expression.operation {
            case .setMap: quantifier = checked.children[0]
            case .functionLiteral: quantifier = checked.children[1]
            default: quantifier = checked
            }
            for _ in 0..<1_000 {
                #expect(quantifier.children[0].resultType == .set(.int))
                quantifier = quantifier.children[1]
            }
        }
    }

    @Test("deep arithmetic and comparison expressions share iterative checking")
    func deepArithmeticAndComparisons() throws {
        let specification = TLASpec(name: "ScalarNesting", variables: [], actions: [], invariants: [])
        let checker = try TypeChecker(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let arithmetic = (0..<1_000).reduce(IRExpr.value(.integer(1))) { nested, index in
            index.isMultiple(of: 2) ? .init(operation: .add, children: [nested, .value(.integer(0))]) : .init(operation: .negate, children: [nested])
        }
        let comparison = (0..<1_000).reduce(IRExpr.value(.boolean(true))) { nested, _ in
            .init(operation: .equal, children: [nested, .value(.boolean(true))])
        }
        #expect(try checker.resolutionScope(arithmetic, expected: .int).resultType == .int)
        #expect(try checker.resolutionScope(comparison, expected: .bool).resultType == .bool)
        #expect(throws: CompilationDiagnostic.self) {
            try checker.type(of: .init(operation: .subset, children: [.value(.integer(1)), .value(.integer(2))]), expected: .bool)
        }
    }

    @Test("Boolean diagnostics retain the failing branch's ancestry and left-to-right order")
    func booleanBranchDiagnostics() throws {
        let specification = TLASpec(name: "BooleanBranches", variables: [], actions: [], invariants: [])
        let checker = try TypeChecker(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let first = IRExpr.init(operation: .and, children: [.init(operation: .not, children: [.value(.integer(1))]), .value(.string("later"))])
        let second = IRExpr.init(operation: .and, children: [.init(operation: .or, children: [.value(.boolean(true)), .value(.boolean(false))]), .init(operation: .not, children: [.value(.integer(1))])])
        for expression in [first, second] {
            do {
                _ = try checker.resolutionScope(expression, expected: .bool)
                Issue.record("A non-Boolean operand must be rejected")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.path.hasSuffix(" <- value <- not <- and"))
            }
        }
    }

    @Test("Incomplete inference identifies the missing field type without an internal expression dump")
    func missingCollectionElement() throws {
        let specification = TLASpec(name: "MissingElementType", variables: [
            .init(name: "accumulator", initialization: .expression(
                .recordLiteral(.init(["execution": .tupleLiteral([])]))), origin: .compiler)
        ], actions: [], invariants: [])
        do {
            _ = try IRProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
            Issue.record("An unresolved element type must not reach Swift emission")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .unresolvedGeneratedValueShape)
            #expect(diagnostic.path == "nativeMachine.variables.accumulator")
            #expect(diagnostic.actual == "type inference could not determine value.execution.element")
            #expect(!diagnostic.description.contains("BinderID"))
        }
    }

    @Test("Expression failures report the operation without dumping nested payloads")
    func expressionFailureIdentifiesOperation() throws {
        let specification = TLASpec(name: "InvalidOperand", variables: [
            .init(name: "count", initialization: .value(.int(0)), origin: .compiler)
        ], actions: [], invariants: [])
        let inference = try TypeChecker(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let payload = String(repeating: "private-expression-payload", count: 1_000)
        let expression = IRExpr.init(operation: .add, children: [.value(.string(payload)), .value(.integer(1))])
        do {
            _ = try inference.resolutionScope(expression, expected: .int)
            Issue.record("String operands must not be accepted as integers")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path.hasSuffix(" <- value <- add"))
            #expect(!diagnostic.description.contains(payload))
            #expect(!diagnostic.description.contains("IRExpr"))
        }
    }
}
