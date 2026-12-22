import SwiftTLACheckedModel
import SwiftTLACompilerSupport
import Testing
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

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
        private(set) var values: [Key: Int] = [.first: 1, .second: 2]
        private(set) var links: Links = [.first: .second, .second: .first]
        @Action mutating func stay() throws { try #when(true) }
        """)
        let verified = try ModelSourceCompiler.parseForExpansion(model).model
        let variable = try #require(verified.program.layout.variables.first { $0.declaration.name == "values" })
        #expect(verified.program.variableTypes[variable.id] == .dictionary(.named("Key"), .int))
        let links = try #require(verified.program.layout.variables.first { $0.declaration.name == "links" })
        #expect(verified.program.variableTypes[links.id] == .dictionary(.named("Key"), .named("Key")))
        var pending: [IRExpr] = []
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
            if case .letValue(let id, false) = expression.operation {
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
        let branches = reverse ? "true ? value : Value.first(1)" : "true ? Value.first(1) : value"
        let model = try declaration("""
        typealias Value = OneOf<Int, Bool>
        private(set) var value: Value = Value.second(false)
        @Action mutating func update() {
            let selected = \(branches)
            value = selected
        }
        """)
        let verified = try ModelSourceCompiler.parseForExpansion(model).model
        let variable = try #require(verified.program.layout.variables.first { $0.declaration.name == "value" })
        #expect(verified.program.variableTypes[variable.id] == .oneOf(.int, .bool))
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
        let parser = ParserSession(scope: .empty.extending(binding: "items", to: .variable("outer"), shape: nil))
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
        let step = inAlgorithm
            ? """
              @TLAName("scopedDomain") @Process private static func run() async throws { try await stay() }
              @Step private mutating func stay() throws { try #when(true) }
              """
            : "@Action mutating func stay() throws { try #when(true) }"
        let model = try declaration("""
        let options: Set<Int>
        @TLAName("stored") private(set) var selected: Int
        init(options: Set<Int>) {
            self.options = options
            selected = #anyOf(options)
        }
        \(step)
        """)
        let program = try ModelSourceCompiler.parseForExpansion(model).model.program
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
        let source = """
            @TLAModel struct LengthSource {
                @TLAName("stored") private(set) var items: [Int] = [1, 2]
                @TLAName("Length") @Invariant var length: Bool {
                    let sequence = items
                    return sequence.count == 2
                }
                @Action mutating func stay() throws { try #when(true) }
            }
            """
        let model = try checkedModel(source: source, declaration: "LengthSource")
        let invariant = try #require(model.claims.first { $0.role == .invariant })
        #expect(invariant.name.tla == "Length")
        #expect(invariant.condition.type == .bool)
        // The local retains the initialized array's shape and resolves .count as a sequence length.
        guard case .binding(let local, let value, let body) = invariant.condition.kind,
              case .field(let field) = value.kind,
              case .apply(.equal, let terms) = body.kind, terms.count == 2,
              case .apply(.arrayCount, let counted) = terms[0].kind, counted.count == 1,
              case .local(let read) = counted[0].kind else {
            Issue.record("Expected an array count through the invariant's local binding.")
            return
        }
        let items = model.fields[field.index]
        #expect(items.name.swift == "items")
        #expect(items.name.tla == "stored")
        #expect(items.type == .array(.int))
        guard case .value(let initial) = items.start, case .arrayLiteral(let elements) = initial.kind else {
            Issue.record("Expected the array's authored starting value.")
            return
        }
        #expect(elements.map(\.kind) == [.int(1), .int(2)])
        #expect(value.type == items.type)
        #expect(model.locals[local.index].name.swift == "sequence")
        #expect(model.locals[local.index].type == .array(.int))
        #expect(read == local)
        #expect(counted[0].type == .array(.int))
        #expect(terms[0].type == .int)
        #expect(terms[1].kind == .int(2))
        #expect(terms[1].type == .int)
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

    @Test("Finite domains preserve every admitted case and empty domain")
    func literalEnumDomainsArePreserved() throws {
        for (initializer, count) in [("[.second, Self.first]", 2), ("[]", 0), ("allCases", 2)] {
            let declaration = try declaration("""
            enum Phase: String, CaseIterable, FiniteTLAValueDomain {
                case first = "e\u{301}", second = "é"
                static let finiteValues: [Self] = \(initializer)
            }
            private(set) var phase: Phase = Phase.first
            @Action mutating func stay() throws { try #when(true) }
            @TLAName("Allowed") @Invariant var allowed: Bool { phase == Phase.first }
            """)
            let enums = try SourceDeclarationTypes.collectEnumVariables(from: declaration.memberBlock.members)
            let domain = try #require(enums.first?.finiteValues)
            #expect(domain.count == count)
            #expect(enums.first?.cases.map(\.name) == ["first", "second"])
            if count > 0 { _ = try ModelSourceCompiler.parseForExpansion(declaration).model }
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
        }
        """)
        #expect(try SourceDeclarationTypes.collectEnumVariables(from: strings.memberBlock.members).first?.cases.first?.value == .string("k1"))
        let integers = try declaration("""
        enum Key: Int, TLAValueType {
            case first = 4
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

    @Test("An exhaustive literal encoding distinguishes a model value from its string spelling")
    func literalEnumCaseEncoding() throws {
        let declaration = try declaration("""
        enum Atom: String, CaseIterable {
            case model = "n1", text
            var tlaValue: TLAValue {
                switch self {
                case .model: .constant(rawValue)
                case .text: .string("n1")
                }
            }
        }
        """)
        let info = try #require(SourceDeclarationTypes.collectEnumVariables(from: declaration.memberBlock.members).first)
        #expect(info.cases.map(\.value) == [.constant("n1"), .string("n1")])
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

    private func declaration(_ members: String) throws -> StructDeclSyntax {
        try #require(Parser.parse(source: "struct Model { \(members) }")
            .statements.first?.item.as(StructDeclSyntax.self))
    }
}
