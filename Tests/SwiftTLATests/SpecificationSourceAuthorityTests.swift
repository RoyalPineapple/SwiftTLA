import SwiftTLACompilerSupport
import Testing
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

@Suite("Specification source authority")
struct SpecificationSourceAuthorityTests {
    @Test("dictionary key checks retain enum identity after later uses refine local bindings", arguments: [
        "enum Key: String, CaseIterable { case first, second }",
        "enum Key: Int, CaseIterable { case first = 1, second = 2 }"
    ])
    func dictionaryKeyBindingIdentity(_ keyDeclaration: String) throws {
        let model = try declaration("""
        \(keyDeclaration)
        typealias Links = [Key: Key]
        struct State {
            var values: [Key: Int] = [.first: 1, .second: 2]
            var links: Links = [.first: .second, .second: .first]
        }
        static var spec: TLASpec {
            #spec(State.self, named: "DictionaryKeyIdentity") { _ in }
        }
        """)
        let verified = try TLASpecVerifier.parseAndVerify(model)
        let variable = try #require(verified.program.layout.variables.first { $0.declaration.name == "values" })
        #expect(verified.program.variableTypes[variable.id] == .dictionary(.named("Key"), .int))
        let links = try #require(verified.program.layout.variables.first { $0.declaration.name == "links" })
        #expect(verified.program.variableTypes[links.id] == .dictionary(.named("Key"), .named("Key")))
        var pending: [CompiledExpression] = []
        for (_, initialization) in verified.program.behavior.initializations {
            guard case .value(let initial) = initialization else {
                Issue.record("Expected an authored dictionary initializer")
                continue
            }
            pending.append(initial)
        }
        var definitions: [BinderID: CompiledValueType] = [:]
        var reads: [(BinderID, CompiledValueType)] = []
        while let expression = pending.popLast() {
            if case .letValue(let id) = expression.operation {
                definitions[id] = expression.children[0].resultType
            }
            if case .boundValue(let id) = expression.operation {
                reads.append((id, expression.resultType))
            }
            pending += expression.children
        }
        #expect(definitions.values.contains(.named("Key")))
        for (id, type) in reads {
            if let declared = definitions[id] { #expect(type == declared) }
        }
    }

    @Test("conditional branches retain the declared union instead of narrowing to one alternative", arguments: [false, true])
    func conditionalUnionContext(_ reverse: Bool) throws {
        let branches = reverse ? "then: value.expr, else: Value.first(1)" : "then: Value.first(1), else: value.expr"
        let model = try declaration("""
        typealias Value = OneOf<Int, Bool>
        struct State { var value: Value = Value.second(false) }
        enum Step: String, CaseIterable, Sendable { case update, Terminating }
        static var spec: TLASpec {
            #spec(State.self, actions: Step.self, named: "ConditionalUnion") { state in
                let value = state.value
                let conditionalUnion = Algorithm(label: "ConditionalUnion") {
                    Do(Step.update) {
                        let selected = If(true, \(branches))
                        Assign(value, to: selected)
                    }
                }
                conditionalUnion
            }
        }
        """)
        let verified = try TLASpecVerifier.parseAndVerify(model)
        let variable = try #require(verified.program.layout.variables.first { $0.declaration.name == "value" })
        #expect(verified.program.variableTypes[variable.id] == .oneOf(.int, .bool))
    }

    @Test("Initializers retain their declared type through parentheses", arguments: [
        ("SetExpr<Entry>.literal()", "SetExpr<Entry>"),
        ("Function<Key, Entry>.literal()", "Function<Key, Entry>"),
        ("Function<Key, Bool>.mapping { _ in true }", "Function<Key, Bool>"),
        ("Pair<Int, String>.literal(1, \"one\")", "Pair<Int, String>"),
        ("ZeroBasedSequence<Int>.filled(with: 0, count: 2)", "ZeroBasedSequence<Int>"),
        ("SetExpr<Int>()", "SetExpr<Int>"),
        ("SetExpr<Int>(1, 2)", "SetExpr<Int>"),
        ("SwiftTLA.SetExpr<Mode>(Mode.idle)", "SwiftTLA.SetExpr<Mode>"),
        ("Mode.idle", "Mode"),
        ("OneOf<Int, String>.first(1)", "OneOf<Int, String>"),
        ("1", "Int"),
        ("true", "Bool"),
        ("\"literal\"", "String")
    ])
    func initializerResultTypes(_ source: String, _ expected: String) throws {
        let scalar: (CompiledValueType, CompiledValue)? = switch expected {
        case "Int": (.int, .integer(1))
        case "Bool": (.bool, .boolean(true))
        case "String": (.string, .string("literal"))
        default: nil
        }
        for shadowsPrimitiveNames in [false, true] {
            let names = shadowsPrimitiveNames ? ["Int", "Bool", "String"] : []
            let metadata = SourceTypeMetadata(enums: [
                .init(typeName: "Mode", cases: [(name: "idle", value: .string("idle"))])
            ] + names.map { .init(typeName: $0, cases: [(name: "other", value: .string("other"))]) })
            let parser = ParserSession(sourceTypes: metadata)
            for depth in [0, 1, 8] {
                let parenthesized = String(repeating: "(", count: depth) + source + String(repeating: ")", count: depth)
                let expression = try #require(Parser.parse(source: parenthesized).statements.first?.item.as(ExprSyntax.self))
                guard let scalar else {
                    #expect(parser.initialValueTypeName(from: expression) == expected)
                    continue
                }
                let specification = SpecParser.parseSpecClosure(named: "InitializerResultTypes",
                    try parseSpecTestClosure("{ let value = Var(\"value\", \(parenthesized)) }"),
                    sourceTypes: metadata)
                try #require(specification.diagnostics.isEmpty)
                let compilation = try specification.compile()
                let program = try CompiledProgram(inputs: SourceTypeResolver(metadata: metadata).resolve(in: compilation))
                let variable = try #require(program.layout.variables.first { $0.declaration.name == "value" })
                #expect(program.variableTypes[variable.id] == scalar.0)
                let states = try CompiledRuntime(compilation: compilation).initialStates()
                try #require(states.count == 1)
                #expect(try states[0].value(for: variable.id) == scalar.1)
            }
        }
    }

    @Test("Subscript operations follow lexical types through renaming and shadowing")
    func subscriptsUseLexicalTypes() throws {
        let parser = ParserSession()
        let tupleScope = ParserSession.TypedFacadeScope.empty.extending(
            binding: "items", to: .variable("storedSequence"), shape: .array(.int))
        let functionScope = tupleScope.extending(
            binding: "items", to: .variable("localFunction"), shape: .dictionary(.int, .array(.int)))
        func decode(_ source: String, scope: ParserSession.TypedFacadeScope) throws -> StateExpr? {
            let expression = try #require(Parser.parse(source: source).statements.first?.item.as(ExprSyntax.self))
            return parser.decodeTypedFacadeValue(expression, scope: scope)
        }
        for source in ["items[1]", "items.expr[1]", "((items))[1]"] {
            #expect(try decode(source, scope: tupleScope)
                == .tupleDynamicAccess(.variable("storedSequence"), .int(1)))
            #expect(try decode(source, scope: functionScope)
                == .functionApply(.variable("localFunction"), .int(1)))
        }
        #expect(try decode("items[1][2]", scope: functionScope)
            == .tupleDynamicAccess(.functionApply(.variable("localFunction"), .int(1)), .int(2)))
    }

    @Test("Collection predicates retain shadowed collections and captured local values", arguments: ["allSatisfy", "contains"])
    func collectionPredicatesUseLexicalScope(_ operation: String) throws {
        let parser = ParserSession()
        parser.sourceScope = .empty.extending(binding: "items", to: .variable("outer"), shape: nil)
        let scope = parser.sourceScope
            .extending(binding: "items", to: .variable("inner"), shape: nil)
            .extending(binding: "bound", to: .variable("limit"), shape: nil)
        let source = "items.\(operation) { item in item == bound }"
        let expression = try #require(Parser.parse(source: source).statements.first?.item.as(ExprSyntax.self))
        let predicates = [
            parser.decodeTypedFacadeValue(expression, scope: scope),
            parser.decodeTypedFacadeValue(expression, scope: scope)
        ]
        for predicate in predicates {
            let parsed = try #require(predicate)
            let domain: StateExpr
            let binder: String
            let body: StateExpr
            switch parsed {
            case .forAll(let set, let parameter, let expression):
                #expect(operation == "allSatisfy")
                (domain, binder, body) = (set, parameter, expression)
            case .exists(let set, let parameter, let expression):
                #expect(operation == "contains")
                (domain, binder, body) = (set, parameter, expression)
            default:
                Issue.record("Expected a collection predicate")
                continue
            }
            #expect(domain == .domain(.variable("inner")))
            #expect(body == .equal(.functionApply(.variable("inner"), .variable(binder)), .variable("limit")))
        }
    }

    @Test("Initial domains retain lexical bindings, declared types, and formal variable names", arguments: [false, true])
    func initialDomainsUseDeclarationContext(_ inAlgorithm: Bool) throws {
        let step = "Do(Label.stay) { state.selected.set(state.selected) }"
        let body = inAlgorithm
            ? "let scopedDomain = Algorithm(label: \"ScopedDomain\") { \(step) }; scopedDomain"
            : step
        let model = try declaration("""
        struct State { @TLAName("stored") var selected: Int }
        enum Label: String, CaseIterable, Sendable { case stay, Terminating }
        static var spec: TLASpec {
            #spec(State.self, actions: Label.self, named: "ScopedDomain") { (scope: SpecificationScope) in
                let options = SetExpr<Int>.literal(1, 2)
                let state = State.initially(in: scope, selected: .oneOf(options))
                \(body)
            }
        }
        """)
        let program = try TLASpecVerifier.parseAndVerify(model).program
        let variable = try #require(program.layout.variables.first { $0.declaration.name == "selected" })
        #expect(variable.formalName == "stored")
        #expect(program.variableTypes[variable.id] == .int)
        guard case .memberOf(let domain) = program.behavior.initializations.first(where: { $0.variable == variable.id })?.initialization else {
            Issue.record("Expected the declared initial domain to survive resolution")
            return
        }
        #expect(domain.resultType == .set(.int))
    }

    @Test("Tuple shape survives source bindings, state initialization, and invariant locals")
    func invariantLocalsPreserveTypes() throws {
        let model = try declaration(#"""
        static var spec: TLASpec {
            #spec("ScopedTuple") { scope in
                let initial = TupleExpr<Int>.literal(1, 2)
                let items = Var<TupleExpr<Int>>("stored", initial)
                Invariant("Length") {
                    let sequence = items.expr
                    sequence.count == 2
                }
                SwiftTLA.Action("stay") { items.stays }
            }
        }
        """#)
        let program = try TLASpecVerifier.parseAndVerify(model).program
        let invariant = try #require(program.behavior.invariants.first)
        #expect(invariant.predicate.expression.children.first?.operation == .tupleLength)
    }

    @Test("Contextual enum cases cannot resolve through another enum", arguments: [false, true])
    func enumContextOwnsShorthandLookup(_ reversed: Bool) throws {
        let declarations: [SourceEnum] = [
            .init(typeName: "First", cases: [("ready", .int(1))]),
            .init(typeName: "Second", cases: [("ready", .int(2)), ("onlySecond", .int(1))])
        ]
        let alias = try #require(Parser.parse(source: "typealias Selected = First").statements.first?.item.as(TypeAliasDeclSyntax.self))
        let parser = ParserSession(sourceTypes: .init(
            aliases: ["Selected": alias.initializer.value],
            enums: reversed ? Array(declarations.reversed()) : declarations
        ))
        func decode(_ source: String, as expectedType: String) throws -> StateExpr? {
            let expression = try #require(Parser.parse(source: source).statements.first?.item.as(ExprSyntax.self))
            return parser.decodeTypedFacadeValue(expression, scope: .empty, expectedEnumType: expectedType)
        }
        for expectedType in ["First", "Selected"] {
            #expect(try decode(".ready", as: expectedType) == .value(.int(1)))
            #expect(try decode("(.ready)", as: expectedType) == .value(.int(1)))
            #expect(try decode(".onlySecond", as: expectedType) == nil)
            #expect(try decode("(.onlySecond)", as: expectedType) == nil)
            #expect(try decode("Selected.ready", as: expectedType) == .value(.int(1)))
            #expect(try decode("Selected.onlySecond", as: expectedType) == nil)
        }
    }

    @Test("Enum initializers preserve explicit owners and reject ambiguous shorthand", arguments: [false, true])
    func enumInitializersRequireUniqueOwners(_ reversed: Bool) throws {
        let declarations: [SourceEnum] = [
            .init(typeName: "First", cases: [("ready", .int(1)), ("onlyFirst", .int(2))]),
            .init(typeName: "Second", cases: [("ready", .int(3)), ("onlySecond", .int(4))])
        ]
        let parser = ParserSession(sourceTypes: .init(enums: reversed ? Array(declarations.reversed()) : declarations))
        func expression(_ source: String) throws -> ExprSyntax {
            try #require(Parser.parse(source: source).statements.first?.item.as(ExprSyntax.self))
        }
        #expect(parser.parseInitialExpr(try expression("First.ready")) == .int(1))
        #expect(parser.parseInitialExpr(try expression("Second.ready")) == .int(3))
        #expect(parser.parseInitialExpr(try expression(".onlyFirst")) == .int(2))
        #expect(parser.parseInitialExpr(try expression("First.onlySecond")) == nil)
        #expect(parser.parseInitialExpr(try expression("Missing.ready")) == nil)
        #expect(parser.parseInitialExpr(try expression(".ready")) == nil)
        #expect(parser.algorithmParseFailure?.contains("ambiguous") == true)
    }

    @Test("Qualified Swift and SwiftTLA inheritance preserves nominal type metadata", arguments: [
        ("Swift.Int, SwiftTLA.TLAValueType", "Int, TLAValueType"),
        ("Swift.String, Swift.CaseIterable", "String, CaseIterable"),
        ("Swift.Int, SwiftTLA.FiniteTLAValueDomain", "Int, FiniteTLAValueDomain")
    ])
    func qualifiedInheritancePreservesTypes(_ qualified: String, _ unqualified: String) throws {
        let model = try declaration("enum Key: \(qualified) { case first }")
        let plain = try declaration("enum Key: \(unqualified) { case first }")
        let qualifiedEnums = try SourceDeclarationTypes.collectEnumVariables(from: model.memberBlock.members)
        let plainEnums = try SourceDeclarationTypes.collectEnumVariables(from: plain.memberBlock.members)
        let qualifiedType = try #require(qualifiedEnums.first)
        let plainType = try #require(plainEnums.first)
        #expect(qualifiedType.cases.map(\.value) == plainType.cases.map(\.value))
        let qualifiedMetadata = try SourceDeclarationTypes.metadata(in: model.memberBlock.members, enums: qualifiedEnums)
        let plainMetadata = try SourceDeclarationTypes.metadata(in: plain.memberBlock.members, enums: plainEnums)
        #expect(qualifiedMetadata.enums.filter(\.isFiniteDomain).map(\.finiteValues) == plainMetadata.enums.filter(\.isFiniteDomain).map(\.finiteValues))
    }

    @Test("Unrelated module names do not establish model enum conformances", arguments: [
        "Other.Int, TLAValueType", "Int, Other.TLAValueType", "String, Other.CaseIterable"
    ])
    func unrelatedInheritanceIsNotModelMetadata(_ inheritance: String) throws {
        let model = try declaration("enum Key: \(inheritance) { case first }")
        #expect(try SourceDeclarationTypes.collectEnumVariables(from: model.memberBlock.members).isEmpty)
    }

    @Test("Duplicate type names are rejected before constructing nominal metadata", arguments: [
        "enum Key: String, CaseIterable { case first }; enum Key: String, CaseIterable { case second }",
        "typealias Key = Int; typealias `Key` = Bool",
        "typealias Key = Int; struct Key {}",
        "enum Key: String, CaseIterable { case first }; struct `Key` {}"
    ])
    func duplicateTypeNamesAreDiagnosed(_ source: String) throws {
        let model = try declaration(source)
        let enums = try SourceDeclarationTypes.collectEnumVariables(from: model.memberBlock.members)
        #expect(throws: ModelMacroError.duplicateTypeDeclaration(typeName: "Key")) {
            _ = try SourceDeclarationTypes.metadata(in: model.memberBlock.members, enums: enums)
        }
    }

    @Test("Enum case names and raw values remain one-to-one", arguments: [
        ("String", "case first, `first`", ModelMacroError.duplicateEnumCase(typeName: "Key", caseName: "first")),
        ("String", "case first = \"same\", second = \"same\"", ModelMacroError.duplicateEnumRawValue(typeName: "Key", caseName: "second")),
        ("Int", "case first = 1, second = 1", ModelMacroError.duplicateEnumRawValue(typeName: "Key", caseName: "second"))
    ])
    func duplicateEnumCasesAreDiagnosed(_ rawType: String, _ cases: String, _ error: ModelMacroError) throws {
        let model = try declaration("enum Key: \(rawType), TLAValueType { \(cases) }")
        #expect(throws: error) {
            _ = try SourceDeclarationTypes.collectEnumVariables(from: model.memberBlock.members)
        }
    }

    @Test("An optional enum reserves the string that represents nil")
    func rejectsAmbiguousOptionalEncoding() throws {
        let cases = #"case empty = "none", alice"#
        let plain = try declaration("enum Rider: String, CaseIterable { \(cases) }")
        #expect(try SourceDeclarationTypes.collectEnumVariables(from: plain.memberBlock.members).count == 1)
        let optional = try declaration("enum Rider: String, NoneEncodedOptionalElement { \(cases) }")
        #expect(throws: CompiledValueType.diagnostic("types.Rider", "the formal string \"none\" is reserved for nil")) {
            _ = try SourceDeclarationTypes.collectEnumVariables(from: optional.memberBlock.members)
        }
    }

    @Test("Direct specification getters retain their inline declaration")
    func directGettersAreAdmitted() throws {
        let getters = [
            "#spec(\"Authority\") {}",
            "return #spec(\"Authority\") {}",
            "get { #spec(\"Authority\") {} }",
            "get { return #spec(\"Authority\") {} }",
            "#spec(\"Authority\", scoped: { scope in })"
        ]
        for getter in getters {
            let declaration = try declaration("static var spec: TLASpec { \(getter) }")
            let source = try #require(try TLASpecVerifier.findSpec(in: declaration.memberBlock.members))
            #expect(source.name == "Authority")
        }
    }

    @Test("Runtime getter statements cannot change the compiled declaration")
    func executableGettersAreRejected() throws {
        let getters = [
            "recordAccess(); return #spec(\"Authority\") {}",
            "if dynamicFlag { return otherSpec }; return #spec(\"Authority\") {}",
            "return #spec(\"Authority\") {}; recordAccess()",
            "defer { recordAccess() }; return #spec(\"Authority\") {}",
            "let ignored = makeValue(); #spec(\"Authority\") {}",
            "get { recordAccess(); return #spec(\"Authority\") {} }",
            "get { #spec(\"Authority\") {} } set { recordAccess() }",
            "get async { #spec(\"Authority\") {} }",
            "dynamicFlag ? otherSpec : #spec(\"Authority\") {}",
            "#spec(\"Authority\", makeBuilder())",
            "#spec(\"Authority\", ignored: makeValue()) {}",
            "#spec(\"Authority\") {} ignored: {}"
        ]
        for getter in getters {
            try expectRejection("static var spec: TLASpec { \(getter) }")
        }
    }

    @Test("A model getter rejects the superseded TLASpec builder form")
    func builderGetterIsRejected() throws {
        try expectRejection("static var spec: TLASpec { TLASpec(\"Authority\") {} }")
    }

    @Test("Specification identity requires one immutable static definition")
    func alternateStorageIsRejected() throws {
        for members in [
            "var spec: TLASpec { #spec(\"Authority\") {} }",
            "static var spec = #spec(\"Authority\") {}",
            "static var spec: TLASpec { #spec(\"Authority\") {} }; static var spec: TLASpec { #spec(\"Other\") {} }"
        ] {
            try expectRejection(members)
        }
    }

    @Test("Finite domains preserve every admitted case and empty domain")
    func literalEnumDomainsArePreserved() throws {
        for (initializer, count) in [("[.second, Self.first]", 2), ("[]", 0), ("allCases", 2)] {
            let declaration = try declaration("""
            enum Phase: String, CaseIterable, FiniteTLAValueDomain {
                case first = "e\u{301}", second = "é"
                static let finiteValues: [Self] = \(initializer)
            }
            static var spec: TLASpec {
                #spec("AliasDomain") { scope in
                    let phase = Var<Phase>("phase")
                    Variable(phase, Phase.first)
                    Invariant("Allowed") { phase.assuming(Phase.self) == Phase.first }
                }
            }
            """)
            let enums = try SourceDeclarationTypes.collectEnumVariables(from: declaration.memberBlock.members)
            let domain = try #require(enums.first?.finiteValues)
            #expect(domain.count == count)
            #expect(enums.first?.cases.map(\.name) == ["first", "second"])
            if count > 0 { _ = try TLASpecVerifier.parseAndVerify(declaration) }
        }
    }

    @Test("Dynamic or partially parsed finite domains cannot silently become all cases")
    func dynamicEnumDomainsAreRejected() throws {
        for member in [
            "static let finiteValues = makeDomain()",
            "static var finiteValues: [Self] { [.first] }",
            "static var finiteValues: [Self] = [.first]",
            "static let finiteValues = [.first, makeCase()]",
            "static let finiteValues = [Other.first]",
            "static let finiteValues = Other.allCases",
            "static let allCases: [Self] = [.first]; static let finiteValues = allCases"
        ] {
            let declaration = try declaration("""
            enum Phase: String, CaseIterable, FiniteTLAValueDomain {
                case first, second
                \(member)
            }
            """)
            #expect(throws: ModelMacroError.dynamicFiniteDomain(typeName: "Phase")) {
                _ = try SourceDeclarationTypes.collectEnumVariables(from: declaration.memberBlock.members)
            }
        }
    }

    @Test("Explicit enum encodings preserve formal atoms and primitive raw values")
    func explicitEnumEncodingsArePreserved() throws {
        for body in [".constant(rawValue)", "return TLAValue.constant(self.rawValue)", "get { .constant(rawValue) }"] {
            let declaration = try declaration("""
            enum Key: String, CaseIterable, FiniteTLAValueDomain {
                case first = "k1", second = "k2"
                var tlaValue: TLAValue { \(body) }
                static let finiteValues: [Self] = [.second]
            }
            """)
            let info = try #require(SourceDeclarationTypes.collectEnumVariables(from: declaration.memberBlock.members).first)
            #expect(info.cases.map(\.value) == [.constant("k1"), .constant("k2")])
            #expect(info.finiteValues == [.constant("k2")])
        }
        let strings = try declaration("""
        enum Key: String, TLAValueType {
            case first = "k1"
            var tlaValue: TLAValue { .string(rawValue) }
        }
        """)
        #expect(try SourceDeclarationTypes.collectEnumVariables(from: strings.memberBlock.members).first?.cases.first?.value == .string("k1"))
        let integers = try declaration("""
        enum Key: Int, TLAValueType {
            case first = 4
            var tlaValue: TLAValue { .int(rawValue) }
        }
        """)
        #expect(try SourceDeclarationTypes.collectEnumVariables(from: integers.memberBlock.members).first?.cases.first?.value == .int(4))
    }

    @Test("Integer enum raw values preserve signed and radix literals")
    func integerEnumLiteralSpellingsAreAdmitted() throws {
        let declaration = try declaration("""
        enum Number: Int, TLAValueType {
            case negative = -0x10, next
            case binary = 0b1010, octal = 0o17
            case minimum = -9223372036854775808
        }
        """)
        let info = try #require(SourceDeclarationTypes.collectEnumVariables(from: declaration.memberBlock.members).first)
        #expect(info.cases.map(\.value) == [.int(-16), .int(-15), .int(10), .int(15), .int(Int.min)])
    }

    @Test("A final maximum integer enum case does not overflow macro expansion")
    func maximumIntegerEnumCasesAreAdmitted() throws {
        for cases in ["case maximum = 9223372036854775807", "case previous = 9223372036854775806, maximum"] {
            let declaration = try declaration("enum Limit: Int, TLAValueType { \(cases) }")
            let info = try #require(SourceDeclarationTypes.collectEnumVariables(from: declaration.memberBlock.members).first)
            #expect(info.cases.last?.value == .int(Int.max))
        }
        let declaration = try declaration("enum Limit: Int, TLAValueType { case maximum = 9223372036854775807, overflow }")
        #expect(throws: ModelMacroError.invalidEnumRawValue(typeName: "Limit", caseName: "overflow")) {
            _ = try SourceDeclarationTypes.collectEnumVariables(from: declaration.memberBlock.members)
        }
    }

    @Test("Escaped enum cases retain semantic names and default raw values")
    func escapedEnumCasesPreserveIdentity() throws {
        let declaration = try declaration("""
        enum Step: String, CaseIterable {
            case `repeat`, normal
            static let finiteValues: [Self] = [Self.`repeat`]
        }
        """)
        let info = try #require(SourceDeclarationTypes.collectEnumVariables(from: declaration.memberBlock.members).first)
        #expect(info.cases.map(\.name) == ["repeat", "normal"])
        #expect(info.cases.map(\.value) == [.string("repeat"), .string("normal")])
        #expect(info.finiteValues == [.string("repeat")])
    }

    @Test("Dynamic enum encodings cannot silently change generated semantics")
    func dynamicEnumEncodingsAreRejected() throws {
        for body in [
            "encode(rawValue)",
            "recordAccess(); return .constant(rawValue)",
            "flag ? .constant(rawValue) : .string(rawValue)",
            #".constant("different")"#,
            ".int(rawValue)",
            "get { .constant(rawValue) } set { recordAccess() }"
        ] {
            let declaration = try declaration("""
            enum Key: String, TLAValueType {
                case first
                var tlaValue: TLAValue { \(body) }
            }
            """)
            #expect(throws: ModelMacroError.unsupportedEnumEncoding(typeName: "Key")) {
                _ = try SourceDeclarationTypes.collectEnumVariables(from: declaration.memberBlock.members)
            }
        }
    }

    @Test("Exhaustive enum encodings preserve each case's formal tag")
    func exhaustiveEnumEncodings() throws {
        let declaration = try declaration("""
        enum Datum: String, FiniteTLAValueDomain {
            case first = "d1", second = "d2", text = "d1_OF_DATUM"
            var tlaValue: TLAValue {
                switch self {
                case .first, .second: return .constant(rawValue)
                case .text: return TLAValue.string(self.rawValue)
                }
            }
        }
        """)
        let info = try #require(SourceDeclarationTypes.collectEnumVariables(from: declaration.memberBlock.members).first)
        #expect(info.cases.map(\.value) == [.constant("d1"), .constant("d2"), .string("d1_OF_DATUM")])
    }

    @Test("Enum encoding switches must be exhaustive, static, and unambiguous", arguments: [
        "switch self { case .first: .constant(rawValue) }",
        "switch self { case .first: .constant(rawValue); default: .string(rawValue) }",
        "switch self { case .first: .constant(rawValue); case .first, .second: .string(rawValue) }",
        "switch self { case .first, .second, .unknown: .constant(rawValue) }",
        "switch self { case .first where flag: .constant(rawValue); case .second: .string(rawValue) }",
        "switch other { case .first: .constant(rawValue); case .second: .string(rawValue) }",
        "switch self { case .first: encode(rawValue); case .second: .string(rawValue) }",
        "switch self { case .first: recordAccess(); return .constant(rawValue); case .second: .string(rawValue) }"
    ])
    func rejectsInvalidEncodingSwitches(_ body: String) throws {
        let declaration = try declaration("""
        enum Datum: String, FiniteTLAValueDomain {
            case first, second
            var tlaValue: TLAValue { \(body) }
        }
        """)
        #expect(throws: ModelMacroError.unsupportedEnumEncoding(typeName: "Datum")) {
            _ = try SourceDeclarationTypes.collectEnumVariables(from: declaration.memberBlock.members)
        }
    }

    private func expectRejection(_ members: String) throws {
        let declaration = try declaration(members)
        #expect(throws: ModelMacroError.nonLiteralSpecification) {
            _ = try TLASpecVerifier.findSpec(in: declaration.memberBlock.members)
        }
    }

    private func declaration(_ members: String) throws -> StructDeclSyntax {
        try #require(Parser.parse(source: "struct Model { \(members) }")
            .statements.first?.item.as(StructDeclSyntax.self))
    }
}
