import SwiftTLACompilerSupport
import SwiftTLAExport
import Foundation
import Testing
@testable import UpstreamParity
@testable import SwiftTLA
import SwiftParser
import SwiftParserDiagnostics
import SwiftSyntax
import SwiftBasicFormat
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct NativeCodeGenerationTests {

    @Test("An external app executes the generated machine after its source is removed")
    func standaloneMachine() throws {
        let client = try runExternalGeneratedConsumer("""
        import Foundation
        import SwiftTLA
        import SwiftTLAMacros
        @TLAModel struct Counter {
            private(set) var count = 0

            @Action mutating func tick() { count += 1 }
        }
        @main struct App {
            static func main() throws {
                try FileManager.default.removeItem(atPath: #filePath)
                var machine = try Counter.Machine.makeMachine()
                try machine.step(.tick)
                print(machine.state.count)
            }
        }
        """)
        try #require(client.status == 0, "\(client.output)")
        #expect(client.output.trimmingCharacters(in: .whitespacesAndNewlines) == "1")
    }

    @Test("Paired compiler output retains the host's parameterless refinement entry")
    func pairedParameterlessRefinementEntry() throws {
        let state = ConfiguredWideIntegerSuccessModel.State(small: 3, maximum: 7, committed: false)
        let mapped = ConfiguredWideIntegerSuccessModel.Machine.RefinementState(small: 3, maximum: 7, committed: false)
        let machine = try ConfiguredWideIntegerSuccessModel.Machine._machineForRefinement(mapped, configuration: .init())
        #expect(machine.state == state)

        let fixture = testSourceFile("ConfiguredWideIntegerOutcomeFixtures.swift")
        let file = Parser.parse(source: try String(contentsOf: fixture, encoding: .utf8))
        let declaration = try #require(file.statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            .first { $0.name.text == "ConfiguredWideIntegerSuccessModel" })
        let model = try ModelSourceCompiler.parseForExpansion(declaration).model
        let swiftMembers = try SwiftBackend.members(for: model)
        let module = try checkedModel(source: file.description, declaration: declaration.name.text, file: fixture.path).exported()
        let machineDeclaration = try #require(swiftMembers.compactMap { $0.as(StructDeclSyntax.self) }
            .first { $0.name.text == "Machine" })
        let entries = machineDeclaration.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }.filter {
            $0.name.text == "_machineForRefinement" &&
                $0.signature.parameterClause.parameters.map(\.firstName.text) == ["_", "configuration"]
        }
        try #require(entries.count == 1, "The paired Swift product lost the macro's refinement entry")
        let swift = swiftMembers.map(\.trimmedDescription).joined(separator: "\n\n")
        Attachment.record(Array(swift.utf8), named: "PairedParameterlessMembers.swift")
        Attachment.record(Array(module.tla.utf8), named: "PairedParameterless.tla")
        let cfg = module.configuration
        Attachment.record(Array(cfg.utf8), named: "PairedParameterless.cfg")
    }

    @Test("finite union ordering emits linear rank switches instead of a Cartesian case table")
    func boundsFiniteUnionOrderingSize() throws {
        // Ordering needs no state; a model with no state and no steps needs no authored struct.
        let compilation = try TLASpec(name: "FiniteOrdering", variables: [], actions: [], invariants: []).compile()
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let first = CompiledValueType.finite((0..<32).map(CompiledValue.integer))
        let second = CompiledValueType.finite((32..<64).map(CompiledValue.integer))
        let declarations = NativeTypeDeclarations(types: [first, second], literals: [], namedDomains: [:])
        let emitter = SwiftEmitter(
            model: try MacroCompilation(program: program, surface: GeneratedSurface(typeName: "FiniteOrdering")), sharedTypes: declarations)
        let generated = try emitter.ordering(.oneOf(first, second))
        let helpers = try emitter.sharedHelperDeclarations().map(\.description).joined(separator: "\n")
        #expect(generated.hasPrefix("FiniteOrdering._nativeOrder"))
        #expect(try emitter.ordering(.oneOf(first, second)) == generated)
        #expect(try emitter.sharedHelperDeclarations().map(\.description).joined(separator: "\n") == helpers)
        #expect((helpers + generated).components(separatedBy: "case ").count - 1 <= 8 * 32)
        for (extra, expectedNative) in [
            ("", true),
            ("\nlet unexpectedFormalValue: SwiftTLA.TLAValue = .int(0)", false),
            ("\nlet unexpectedFormalValue = SwiftTLA.TLAValue.int(0)", false)
        ] {
            let candidate = generated + extra
            if !expectedNative {
                #expect(candidate != generated)
                #expect(candidate.components(separatedBy: "unexpectedFormalValue").count == 2)
            }
            let syntax = Parser.parse(source: "struct Expansion {\n\(helpers)\nstatic let order = \(candidate)\n}")
            #expect(!syntax.hasError)
            let tokens = Array(syntax.tokens(viewMode: .sourceAccurate))
            let nativeOnly = tokens.enumerated().allSatisfy { index, token in
                token.tokenKind != .identifier("TLAValue") || (
                    tokens[..<index].suffix(2).map(\.text) == ["SwiftTLA", "."]
                    && [[".", "IntegerLiteralType"], [".", "BooleanLiteralType"],
                        [".", "StringLiteralType"]].contains(tokens.dropFirst(index + 1).prefix(2).map(\.text)))
            }
            #expect(nativeOnly == expectedNative)
        }
    }

    @Test("Cross ordering the same payload enum uses its declared ordering")
    func ordersMatchingPayloadEnums() throws {
        let source = Parser.parse(source: """
        struct TaggedOrder {
            enum Value: Hashable, Sendable { case absent; case present(Int) }
            private(set) var value: Value = .absent
            @Action mutating func replace() { value = Value.present(1) }
        }
        """)
        let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let model = try ModelSourceCompiler.parseForExpansion(declaration).model
        let emitter = SwiftEmitter(model: model)
        let type = CompiledValueType.named("Value")
        #expect(try emitter.crossOrdering(type, type) == emitter.ordering(type))
    }

    @Test("A derived property reads a payload enum through a switch expression")
    func derivedPayloadSwitch() throws {
        let source = """
        @TLAModel struct DerivedPayload {
            enum Value: Hashable, Sendable { case absent; case present(Int) }
            private(set) var value: Value = .absent
            var amount: Int {
                switch value {
                case .absent: 0
                case .present(let amount): amount
                }
            }
            @Action mutating func replace() { value = Value.present(amount + 1) }
        }
        """
        let turn = try CheckedTurn(source: source, declaration: "DerivedPayload")
        #expect(try turn.definition("amount") == #"IF value.tag = "absent" THEN 0 ELSE LET amount2 == value.values[1] IN amount2"#)
        #expect(try turn.definition("replace").contains(#"[tag |-> "present", values |-> <<amount + 1>>]"#))
    }

    @Test("Bound parameters retain source APIs and valid emitted declaration names")
    func preservesBindingNames() throws {
        for (sourceName, expected) in [("amount", "amount"), ("WF_amount", "_WF_amount"),
                                       ("SF_amount", "_SF_amount"), ("_1", "v_1"),
                                       ("TRUE", "TRUE_1"), ("FALSE", "FALSE_1"), ("BOOLEAN", "BOOLEAN_1"), ("STRING", "STRING_1")] {
            let compilation = try TLASpec(name: "BindingNames", variables: [
                .init(name: "count", initial: .int(0))
            ], actions: [.init(name: "advance", body: .assign(.named("count"), .variable(sourceName)),
                bindings: [.init(name: sourceName, values: [.int(1), .int(2)])])], invariants: []).compile()
            let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
            let parameter = try #require(program.behavior.actions.first?.bindings.first?.binder)
            let name = try #require(compilation.bindings.binderName(parameter))
            #expect(name == expected)
            #expect(program.binderNames[parameter] == name)
            let api = try GeneratedMachineAPI(layout: program.layout, actions: program.behavior.actions)
            #expect(api.actions.first?.bindings.first?.swiftIdentifier == sourceName)
            #expect(api.actions.first?.bindings.first?.isPublic == true)

            // The machine steps through the author's method, so the emitted declaration comes from an authored action
            // whose parameter has the same source name.
            let source = Parser.parse(source: """
            struct BindingNames {
                var count: Int = 0
                @Action mutating func advance(@In(1...2) \(sourceName): Int) { count = \(sourceName) }
            }
            """)
            let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
            let model = try ModelSourceCompiler.parseForExpansion(declaration).model
            let authored = try #require(model.program.behavior.actions.first?.bindings.first?.binder)
            let authoredName = try #require(model.program.binderNames[authored])
            #expect(authoredName == expected)
            let authoredAPI = try GeneratedMachineAPI(layout: model.program.layout, actions: model.program.behavior.actions)
            #expect(authoredAPI.actions.first?.bindings.first?.swiftIdentifier == sourceName)
            var emitter = SwiftEmitter(model: model)
            let generated = try emitter.machineMembers().map(\.description).joined(separator: "\n")
            #expect(generated.contains("_\(authoredName)_\(authored.ordinal)"))
            #expect(!Parser.parse(source: "struct Expansion {\n\(generated)\n}").hasError)
        }
    }

    @Test("Record construction and access retain keys across execution and TLA rendering", arguments: [
        ("z", true), ("IF", true), ("WF_", true), ("_", true),
        ("WF_z", false), ("SF_z", false), ("_1", false)
    ])
    func recordFieldNames(field: String, bareField: Bool) throws {
        let record = StateRecordExpression([
            .init(name: field, value: .variable("count")),
            .init(name: "a", value: .variable("__RecordIdentity_record0"))
        ])
        let domain = StateExpr.unionAll(.setMap(.setMap(.recordLiteral(.init([
            .init(name: field, value: .variable("second")),
            .init(name: "a", value: .variable("first"))
        ])), "second", .value(.set([.int(0), .int(1)]))),
            "first", .value(.set([.int(0), .int(1)]))))
        var specification = TLASpec(name: "RecordIdentity", variables: [
            .init(name: "count", initial: .int(0)),
            .init(name: "__RecordIdentity_record0", initial: .int(2)),
            .init(name: "raw", initial: .record(TLARecord([
                .init(field, .int(0)), .init("a", .constant("__tla_fn_0"))
            ])))
        ], actions: [], invariants: [
            .init(name: "Equal", body: .equal(.recordLiteral(record), .recordLiteral(record))),
            .init(name: "Read", body: .equal(.recordAccess(.recordLiteral(record), field), .int(0))),
            .init(name: "Domain", body: .equal(.cardinality(domain), .int(4)))
        ])
        if field == "z" {
            specification.invariants.append(.init(name: "Empty", body: .equal(
                .recordLiteral(StateRecordExpression(orderedFields: [])), .value(.record(TLARecord([]))))))
        }
        if field == "WF_z" {
            let failing = StateRecordExpression(orderedFields: [
                .init(name: field, value: .int(0)),
                .init(name: "a", value: .divide(.int(1), .int(0)))
            ])
            specification.invariants.append(.init(name: "StrictRead", body: .equal(
                .recordAccess(.recordLiteral(failing), field), .int(0))))
        }
        let compilation = try specification.compile()
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let predicate = try #require(program.behavior.invariants.first?.loweredQuery).expression
        let constructor = try #require(predicate.children.first)
        guard case .recordLiteral(let fields) = constructor.operation else {
            Issue.record("Expected resolved record construction")
            return
        }
        #expect(fields == ["a", field].sorted())
        #expect(constructor.children.map(\.resultType) == [.int, .int])
        var values: [CompiledValue] = fields.map { .integer($0 == "a" ? 2 : 0) }
        try constructor.operation.apply(to: &values, operandCount: 2)
        #expect(values == [.record(CompiledRecord([
            .init(key: .string("a"), value: .integer(2)),
            .init(key: .string(field), value: .integer(0))
        ]))])
        let read = try #require(program.behavior.invariants.first { $0.name == "Read" }?.loweredQuery)
        let access = try #require(read.expression.children.first)
        #expect(access.operation == .recordAccess(field))
        #expect(access.resultType == .int)
        try access.operation.apply(to: &values, operandCount: 1)
        #expect(values == [.integer(0)])
        let evaluator = IREvaluator(variableValues: [:], operators: compilation.semantics.operators)
        if field == "z" {
            let empty = try #require(program.behavior.invariants.first { $0.name == "Empty" }?.loweredQuery)
            #expect(try evaluator.evaluate(empty.expression) == .boolean(true))
        }
        if field == "WF_z" {
            let strict = try #require(program.behavior.invariants.first { $0.name == "StrictRead" }?.loweredQuery)
            #expect(throws: EvalError.divisionByZero) { try evaluator.evaluate(strict.expression) }
        }

        let swift = field == "_" ? "`_`" : field
        let turn = try CheckedTurn(source: """
            @TLAModel struct RecordIdentity {
                struct Pair: Hashable { var \(swift): Int; var a: Int }
                private(set) var count = 0
                private(set) var __RecordIdentity_record0 = 2
                private(set) var raw = Pair(\(swift): 0, a: 2)
                @Action mutating func update() { raw.\(swift) = count }
                @Invariant var Equal: Bool { Pair(\(swift): count, a: __RecordIdentity_record0) == raw }
                @Invariant var Read: Bool { raw.\(swift) == 0 }
                @Invariant var Domain: Bool {
                    Set((0...1).flatMap { first in
                        (0...1).map { second in Pair(\(swift): second, a: first) }
                    }).count == 4
                }
                @Invariant var StrictRead: Bool { Pair(\(swift): count, a: 1 / 0).\(swift) == 0 }
            }
            """, declaration: "RecordIdentity")
        let equal = try turn.definition("Equal")
        let formalDomain = try turn.definition("Domain")
        let strict = try turn.definition("StrictRead")
        #expect(strict.components(separatedBy: "SwiftDiv(1, 0)").count == 2)
        #expect(try turn.definition("StrictRead_defined") == "0 /= 0")
        #expect(equal.components(separatedBy: "__RecordIdentity_record0").count == 2)
        if bareField {
            #expect(equal == "[\(field) |-> count, a |-> __RecordIdentity_record0] = raw")
            #expect(try turn.definition("Read") == "raw.\(field) = 0")
            #expect(try turn.definition("update").contains("[raw EXCEPT !.\(field) = count]"))
        } else {
            #expect(equal == "\"\(field)\" :> count @@ \"a\" :> __RecordIdentity_record0 = raw")
            #expect(try turn.definition("Read") == "raw[\"\(field)\"] = 0")
            #expect(try turn.definition("update").contains("[raw EXCEPT ![\"\(field)\"] = count]"))
            #expect(!turn.bundle.tla.contains("\(field) |-> "))
            #expect(!turn.bundle.tla.contains(".\(field)"))
        }
        if field == "z" {
            #expect(formalDomain.contains("Cardinality([z: 0..1, a: 0..1]) = 4"))
        } else {
            #expect(!formalDomain.contains("\(field): "))
            #expect(formalDomain.contains("Cardinality(UNION "))
            #expect(formalDomain.contains(#"second \in 0..1"#))
            #expect(formalDomain.contains(#"first \in 0..1"#))
            #expect(try turn.definition("TypeOK").contains("DOMAIN raw = {\"\(field)\", \"a\"}"))
        }
    }

    @Test("Fixed record updates omit unused storage while retaining operand evaluation")
    func fixedRecordUpdatesAvoidUnusedBindings() throws {
        // A one-field record whose only field is replaced: the original is evaluated but not stored, and the key is
        // fixed. Emitted directly, since the machine no longer generates action updates from a specification.
        let recordType = CompiledValueType.record([.init(name: "count", type: .int)])
        let compilation = try TLASpec(name: "RecordUpdate", variables: [], actions: [], invariants: []).compile()
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let declarations = NativeTypeDeclarations(types: [recordType], literals: [], namedDomains: [:])
        var emitter = SwiftEmitter(
            model: try MacroCompilation(program: program, surface: GeneratedSurface(typeName: "RecordUpdate")), sharedTypes: declarations)
        let original = IRExpr(operation: .value(.record(.init([.init(key: .string("count"), value: .integer(0))]))),
            resultType: recordType, children: [])
        let key = IRExpr(operation: .value(.string("count")), resultType: .string, children: [])
        let replacement = IRExpr(operation: .value(.integer(1)), resultType: .int, children: [])
        let update = IRExpr(operation: .except, resultType: recordType, children: [original, key, replacement])
        let operand = try emitter.expression(original)
        let generated = try emitter.expression(update)
        #expect(!generated.contains("let _updatedKey"))
        #expect(!generated.contains("let _originalValue"))
        #expect(generated.contains("_ = \(operand)"))
        #expect(generated.contains("let _replacementValue"))
        #expect(!Parser.parse(source: "struct Expansion {\nstatic let updated = \(generated)\n}").hasError)
    }

    @Test("Resolved checked views retain their formal constraint and failure behavior")
    func resolvedViewsPreserveConstraints() throws {
        let specification = TLASpec(name: "CheckedView", variables: [], actions: [], invariants: [
            .init(name: "Valid", body: .equal(.assertView(.int(1), .integer), .int(1)))
        ])
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let predicate = try #require(program.behavior.invariants.first?.loweredQuery).expression
        let view = try #require(predicate.children.first)
        #expect(view.operation == .assertView(.integer))
        #expect(view.resultType == .int)
        var values: [CompiledValue] = [.boolean(false), .integer(1)]
        try view.operation.apply(to: &values, operandCount: 1)
        #expect(values == [.boolean(false), .integer(1)])
        var invalid: [CompiledValue] = [.string("one")]
        #expect(throws: EvalError.noMatchingCase) {
            try view.operation.apply(to: &invalid, operandCount: 1)
        }
    }

    @Test("Resolution plans each execution and temporal function once")
    func plansReachableFunctions() throws {
        func call(_ name: String, _ argument: StateExpr) -> StateExpr {
            .operatorApplication(.reference(name, arity: 1), [.value(argument)])
        }
        let specification = TLASpec(name: "FunctionPlanning", variables: [.init(name: "count", initial: .int(0))], actions: [
            .init(name: "advance", body: .assign(.named("count"), call("Increment", .variable("count")))),
            .init(name: "reset", body: .assign(.named("count"), call("Increment", .int(0))))
        ], invariants: [], temporalProperties: [.init(name: "PositiveCount", expr: .always(call("Positive", .variable("count"))))],
            formalOperatorDefinitions: [
                .init(name: "Increment", parameters: [.value("value")],
                    body: .add(.tupleAccess(.tupleLiteral([.variable("value"), .value(.int(1))]), 1), .int(1))),
                .init(name: "Positive", parameters: [.value("value")],
                    body: .greaterThan(.tupleAccess(.tupleLiteral([.variable("value"), .value(.string("formal-only"))]), 1), .int(0)))
            ])
        let compilation = try specification.compile()
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        #expect(program.functions.count == 2)
        let property = try #require(program.behavior.temporalProperties.first)
        guard case .always(let predicate) = property.expression,
              case .call(let temporalFunction) = predicate.expression.operation else {
            Issue.record("Expected a resolved temporal function call")
            return
        }
        #expect(program.functions.indices.contains(temporalFunction.ordinal))
        // The machine no longer generates a step from a specification, so the operator bodies it planned for the
        // actions are gone; an authored machine runs the author's helpers.
    }

    @Test("Predicate dependencies retain transitive enabledness through resolution")
    func predicateEnablednessDependencies() throws {
        let specification = TLASpec(name: "InvariantDependencies", variables: [
            .init(name: "count", initial: .int(0))
        ], actions: [
            .init(name: "ready", body: .and(
                .guard_(.lessThan(.variable("count"), .value(.int(1)))), .unchanged(.named("count")))),
            .init(name: "advance", body: .and(
                .guard_(.enabledAction("ready")), .assign(.named("count"), .value(.int(1)))))
        ], invariants: [.init(name: "CanAdvance", body: .enabledAction("advance"))],
            temporalProperties: [.init(name: "AlwaysCanAdvance", expr: .always(.enabledAction("advance")))],
            constraints: [.init(.or(.equal(.variable("count"), .value(.int(0))), .not(.enabledAction("ready"))))])
        let compilation = try specification.compile()
        let ready = try #require(compilation.semantics.behavior.actions.testActionID(named: "ready"))
        let advance = try #require(compilation.semantics.behavior.actions.testActionID(named: "advance"))
        let invariant = try #require(compilation.semantics.behavior.invariants.first)
        let lowered = try #require(invariant.loweredQuery)
        #expect(lowered.enabledActions == [ready, advance])
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let resolved = try #require(program.behavior.invariants.first)
        #expect(resolved.id == invariant.id)
        #expect(resolved.name == "CanAdvance")
        let typed = try #require(resolved.loweredQuery)
        #expect(typed.enabledActions == lowered.enabledActions)
        #expect(typed.expression.resultType == .bool)
        try #require(compilation.semantics.behavior.constraints.count == 1)
        let constraint = try #require(compilation.semantics.behavior.constraints.first?.loweredQuery)
        #expect(constraint.enabledActions == [ready])
        try #require(program.behavior.constraints.count == 1)
        let typedConstraint = try #require(program.behavior.constraints.first?.loweredQuery)
        #expect(typedConstraint.enabledActions == [ready])
        let temporal = try #require(program.behavior.temporalProperties.first)
        guard case .always(let predicate) = temporal.expression else {
            Issue.record("Expected an always predicate")
            return
        }
        #expect(predicate.enabledActions == [ready, advance])
        #expect(predicate.expression.resultType == .bool)
    }

    @Test("Enum emission uses resolved formal order rather than declaration order")
    func resolvedEnumOrdering() throws {
        let compilation = try TLASpec(name: "EnumOrdering", variables: [], actions: [], invariants: []).compile()
        let program = try IRProgram(inputs: SourceTypeResolver(metadata: .init(enums: [
            .init(typeName: "Priority", cases: [(name: "high", value: .int(10)), (name: "low", value: .int(1))])
        ])).resolve(in: compilation))
        let model = try MacroCompilation(program: program, surface: GeneratedSurface(typeName: "EnumOrdering"))
        let emitter = SwiftEmitter(model: model)
        #expect(program.enums.cases["Priority"]?.map(\.name) == ["low", "high"])
        #expect(program.enums.domains["Priority"] == [.integer(1), .integer(10)])
        #expect(try emitter.literal(.integer(10), as: .named("Priority")) == "Priority.`high`")
        _ = try emitter.ordering(.named("Priority"))
        let ordering = try emitter.sharedHelperDeclarations().map(\.description).joined(separator: "\n")
        #expect(ordering.contains("case .`low`: return 0"))
        #expect(ordering.contains("case .`high`: return 1"))
    }

    @Test("Native model values use their declared identity in Swift and formal export")
    func readableModelValueEmission() throws {
        // The value declarations, literal and formal conversion need no state; a model with no state and no steps
        // needs no authored struct.
        let specification = TLASpec(name: "ModelValues", variables: [], actions: [], invariants: [])
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let declarations = NativeTypeDeclarations(types: [.modelValue], literals: [.constant("nodeA")], namedDomains: [:])
        let emitter = SwiftEmitter(
            model: try MacroCompilation(program: program, surface: GeneratedSurface(typeName: "ModelValues")), sharedTypes: declarations)
        let generated = try emitter.valueTypeDeclarations().map(\.description).joined(separator: "\n")
        #expect(generated.contains("enum _ModelValue"))
        #expect(generated.contains("case nodeA = \"nodeA\""))
        #expect(try emitter.literal(.constant("nodeA"), as: .modelValue) == "_ModelValue.nodeA")
        #expect(try emitter.formalValueExpression("value", type: .modelValue).contains("TLAValue.constant("))
    }

    @Test("Model value declarations include nested literals and referenced domains before emission")
    func modelValuesAreResolved() {
        let declarations = NativeTypeDeclarations(
            types: [.modelValue, .named("Choice"), .finite([.constant("finite")])],
            literals: [
                .function([.constant("key"): .tuple([.constant("nested")])]),
                .set([.constant("nested"), .constant("set")]),
                .record(.init([.init(key: .string("field"), value: .constant("record"))]))
            ],
            namedDomains: ["Choice": [.constant("named")], "Unused": [.constant("unused")]]
        )
        #expect(declarations.modelValueCases.keys.sorted() == ["finite", "key", "named", "nested", "record", "set"])
        #expect(declarations.modelValueCases["nested"] == "nested")
        #expect(declarations.modelValueCases["unused"] == nil)
    }

    @Test("Generated type declarations include nested fields once before emission")
    func nestedTypeDeclarations() {
        let finite = CompiledValueType.finite([.integer(1), .string("missing")])
        let record = CompiledValueType.record([.init(name: "value", type: .set(finite))])
        let union = CompiledValueType.union([.int, record])
        let declarations = NativeTypeDeclarations(types: [union, record, union], literals: [], namedDomains: [:])
        #expect(declarations.records == [record])
        #expect(declarations.unions == [union])
        #expect(declarations.finiteValues == [[.integer(1), .string("missing")]])
        #expect(declarations.names.count == 3)
    }

    @Test("Shared predicates emit one local function per checked expression")
    func sharedPredicateDeclarations() throws {
        let compilation = try TLASpec(name: "SharedPredicates", variables: [], actions: [], invariants: []).compile()
        let leaf = IRExpr(operation: .value(.boolean(true)),
            resultType: .bool, children: [])
        let root = IRExpr(operation: .and,
            resultType: .bool, children: [leaf, leaf])
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let model = try MacroCompilation(program: program, surface: GeneratedSurface(typeName: "SharedPredicates"))
        var emitter = SwiftEmitter(model: model)
        let source = try emitter.booleanExpression(root, state: "state.", substitutions: [:], activeFunctions: [])
        #expect(source.components(separatedBy: "func _predicate0()").count == 2)
        #expect(source.components(separatedBy: "func _predicate1()").count == 2)
        #expect(source.contains("return try _predicate0() && _predicate0()"))
        #expect(!Parser.parse(source: source).hasError)
    }

    @Test("Resolved call targets retain each specialization's types")
    func resolvedCallTypes() throws {
        func identity(_ argument: StateExpr) -> StateExpr {
            .operatorApplication(.reference("Identity", arity: 1), [.value(argument)])
        }
        let specification = TLASpec(name: "CallTypes", variables: [
            .init(name: "number", initial: .int(0)), .init(name: "flag", initial: .bool(false))
        ], actions: [.init(name: "update", body: .and(
            .assign(.named("number"), identity(.int(1))), .assign(.named("flag"), identity(.bool(true)))))
        ], invariants: [], formalOperatorDefinitions: [
            .init(name: "Identity", parameters: [.value("value")], body: .variable("value"))
        ])
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        var calls: [IRExpr] = []
        for action in program.behavior.actions {
            _ = action.traverse(mode: .read, observe: { _, _ in }) { expression, _, _ in
                if case .call = expression.operation { calls.append(expression) }
                return expression
            }
        }
        #expect(calls.count == 2)
        #expect(Set(calls.map(\.resultType)) == [.int, .bool])
        for expression in calls {
            guard case .call(let target) = expression.operation else {
                Issue.record("A named operator must resolve to a function")
                continue
            }
            let function = program[target]
            #expect(function.parameters.map(\.type) == expression.children.map(\.resultType))
            #expect(function.resultType == expression.resultType)
        }
    }

    @Test("Models without actions omit unreachable dispatch methods")
    func actionlessModelsOmitDispatch() throws {
        let source = Parser.parse(source: """
        struct StateOnly {
            var count: Int = 0
        }
        """)
        let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let model = try ModelSourceCompiler.parseForExpansion(declaration).model
        var emitter = SwiftEmitter(model: model)
        let generated = try emitter.machineMembers().map(\.description).joined(separator: "\n")
        #expect(generated.contains("func enabledActions()"))
        #expect(!generated.contains("func isEnabled("))
        #expect(generated.contains("func successors()"))
        #expect(!generated.contains("func successors(for:"))
        #expect(!generated.contains("func send("))
        #expect(!generated.contains("switch action"))
    }

    @Test("Generated execution uses typed Swift without formal runtime machinery")
    func emittedMachineExecutesSwift() throws {
        let source = Parser.parse(source: """
        struct NativeCounter {
            var count: Int = 0
            @Action mutating func advance() throws {
                try #when(count < 3)
                count += 1
            }
        }
        """)
        let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let model = try ModelSourceCompiler.parseForExpansion(declaration).model
        var emitter = SwiftEmitter(model: model)
        let members = try emitter.machineMembers()
        let generated = members.map(\.description).joined(separator: "\n")
        for forbidden in ["Self.spec", ".compile()", "CompiledRuntime", "IREvaluator",
                          "CompiledState", "CompiledValue", "Decoder", "_GeneratedMachineStorage"] {
            #expect(!generated.contains(forbidden), "Execution unexpectedly references \(forbidden)")
        }
        // Cache restoration must compare the rebuilt projection with the saved one.
        // Stepping the machine must never restore a cache entry or project a state.
        let restoration = members.compactMap { $0.as(FunctionDeclSyntax.self) }.filter { $0.name.text == "_restoringReductionState" }
        #expect(restoration.count == 1)
        #expect(restoration.first?.description.contains("formalProjection(of: _result.snapshot) == _saved") == true)
        let exportMethods: Set<String> = ["formalProjection", "formalCall", "_formalCall", "_search", "_capture", "_viewProjection",
                                          "_formalInteractions", "_checkInteractions", "__swifttlaInteractionProjection", "_systemFormalCall",
                                          "_restoringReductionState"]
        let execution = members.filter {
            if let scenario = $0.as(StructDeclSyntax.self) { return !scenario.name.text.hasPrefix("__SwiftTLAViewKey") }
            guard let function = $0.as(FunctionDeclSyntax.self) else { return true }
            return !exportMethods.contains(function.name.text)
        }.map(\.description).joined(separator: "\n")
        for (extra, expectedNative) in [
            ("", true),
            ("\nlet unexpectedFormalValue: SwiftTLA.TLAValue = .int(0)", false),
            ("\nlet unexpectedFormalValue = SwiftTLA.TLAValue.int(0)", false)
        ] {
            let candidate = execution + extra
            if !expectedNative {
                #expect(candidate != execution)
                #expect(candidate.components(separatedBy: "unexpectedFormalValue").count == 2)
            }
            let syntax = Parser.parse(source: "struct Expansion {\n\(candidate)\n}")
            #expect(!syntax.hasError)
            let tokens = Array(syntax.tokens(viewMode: .sourceAccurate))
            let nativeOnly = tokens.enumerated().allSatisfy { index, token in
                token.tokenKind != .identifier("TLAValue") || (
                    tokens[..<index].suffix(2).map(\.text) == ["SwiftTLA", "."]
                    && [[".", "IntegerLiteralType"], [".", "BooleanLiteralType"],
                        [".", "StringLiteralType"]].contains(tokens.dropFirst(index + 1).prefix(2).map(\.text)))
            }
            #expect(nativeOnly == expectedNative)
        }
        #expect(!execution.contains("_restoringReductionState("))
        #expect(!execution.contains("formalProjection("))
        #expect(!execution.contains("formalCall("))
        #expect(generated.contains("switch action"))
        #expect(generated.contains("guard"))
        #expect(!generated.contains("func _enabledActions"))
        #expect(!generated.contains("func _isEnabled"))
        #expect(!model.program.behavior.actions.contains {
            $0.declaration.name == CompilerControlSymbol.terminatingAction.rawValue
        })
        #expect(model.program.behavior.actions.contains { $0.declaration.name == "advance" })
        #expect(!generated.contains("func isTerminated()"))
        #expect(!Parser.parse(source: "struct Expansion {\n\(generated)\n}").hasError)
        print("native-code-generation model=counter declarations=\(members.count) sourceBytes=\(generated.utf8.count)")
    }

    @Test("Finite union state preserves declared Swift alternatives without anonymous replacement")
    func finiteUnionPreservesDeclaredTypes() throws {
        let source = Parser.parse(source: """
        struct NativeUnion {
            enum Left: CaseIterable {
                case left
            }
            enum Right: CaseIterable {
                case right
            }
            enum Foreign: CaseIterable {
                case outside
            }
            typealias Value = OneOf<Left, Right>
            var value: Value = OneOf<Left, Right>.first(Left.left)
            @Action mutating func advance() {
                value = OneOf<Left, Right>.second(Right.right)
            }
        }
        """)
        let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let model = try ModelSourceCompiler.parseForExpansion(declaration).model
        var emitter = SwiftEmitter(model: model)
        let generated = try emitter.machineMembers().map(\.description).joined(separator: "\n")
        let value = try #require(model.program.layout.variables.first { $0.declaration.name == "value" })
        #expect(model.program.variableTypes[value.id] == .oneOf(.named("Left"), .named("Right")))
        #expect(!NativeTypeDeclarations(model: model).finiteValues.contains([.constant("left"), .constant("right")]))
        let slot = try #require(nativeVariableSlots(model.program.layout)[value.id])
        #expect(generated.contains("let \(slot): OneOf<Left, Right> = "))
        #expect(!generated.contains("case member_outside"))
        #expect(!generated.contains("public let value: _ModelValue"))
        #expect(!Parser.parse(source: "struct Expansion {\n\(generated)\n}").hasError)
    }
}

extension NativeCodeGenerationTests {
    @Test("nested value conditionals emit on a 512 KiB secondary thread")
    func nestedValueEmissionFitsASecondaryThreadStack() async throws {
        // The conditionals read no state; a model with no state and no steps needs no authored struct.
        let compilation = try TLASpec(name: "NestedValueEmission", variables: [], actions: [], invariants: []).compile()
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let model = try MacroCompilation(program: program, surface: GeneratedSurface(typeName: "NestedValueEmission"))
        let condition = IRExpr(operation: .value(.boolean(true)), resultType: .bool, children: [])
        let leaf = IRExpr(operation: .value(.integer(0)), resultType: .int, children: [])
        let depth = 1...40
        let expression = depth.reduce(leaf) { inner, value in
            let alternative = IRExpr(operation: .value(.integer(value)), resultType: .int, children: [])
            return IRExpr(operation: .ifThenElse, resultType: .int, children: [condition, inner, alternative])
        }

        // Only emission runs on the small stack. A value conditional visits each nested operand through
        // the general dispatcher. Building the typed tree here keeps source parsing and outlining out of the test.
        let emitted: String = try await withCheckedThrowingContinuation { continuation in
            let thread = Thread {
                continuation.resume(with: Result {
                    var emitter = SwiftEmitter(model: model)
                    return try emitter.expression(expression)
                })
            }
            thread.stackSize = 512 * 1024
            thread.start()
        }

        let expected = depth.reduce("0") { inner, alternative in "(true ? \(inner) : \(alternative))" }
        #expect(emitted == expected)
    }

    @Test("Nested predicates emit Swift that remains valid after macro formatting")
    func nestedPredicateEmission() throws {
        // The predicate reads no state, so it is emitted directly from a model with no state and no steps.
        let leaf = StateExpr.forAll(.set(["ready"]), "member", .equal(.variable("member"), .value(.string("ready"))))
        let predicate = (0..<8).reduce(leaf) { expression, _ in .and(leaf, expression) }
        let compilation = try TLASpec(name: "NestedPredicates", variables: [], actions: [],
            invariants: [.init(name: "Nested", body: predicate)]).compile()
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let expression = try #require(program.behavior.invariants.first?.loweredQuery).expression
        #expect(expression.operation == .and)
        let model = try MacroCompilation(program: program, surface: GeneratedSurface(typeName: "NestedPredicates"))
        var emitter = SwiftEmitter(model: model)
        let emitted = try emitter.booleanExpression(expression, state: "state.", substitutions: [:], activeFunctions: [])
        let declaration = "static func nested() throws -> Bool {\nreturn \(emitted)\n}"
        let formatted = Parser.parse(source: declaration).formatted().description
        for source in [declaration, formatted] {
            let syntax = Parser.parse(source: "struct Expansion {\n\(source)\n}")
            #expect(!syntax.hasError, "\(ParseDiagnosticsGenerator.diagnostics(for: syntax).map(\.message))")
        }
    }

    @Test("Nested source updates preserve scoped variables through parentheses")
    func nestedSourceUpdates() throws {
        let declaration = try Self.nestedSourceDeclaration()
        let model = try ModelSourceCompiler.parseForExpansion(declaration).model
        #expect(model.program.behavior.actions.contains { $0.declaration.name == "advance" })
    }

    /// A Darwin secondary thread, a Swift Testing worker among them, has a 512 KB stack. In a debug build the
    /// compiler's frames for this model once took about 515 KB, and the test process died of a stack overflow on
    /// the Mac. It now takes about 300 KB on Linux. The limit here is 448 KB: on Linux a 512 KB thread still ran
    /// the old compiler, a 448 KB one did not.
    @Test("A model with nested source updates compiles on a thread with a 448 KB stack")
    func nestedSourceUpdatesFitASecondaryThreadStack() async throws {
        let declaration = try Self.nestedSourceDeclaration()
        let identity = try await withCheckedThrowingContinuation { continuation in
            let thread = Thread {
                continuation.resume(with: Result { try ModelSourceCompiler.parseForExpansion(declaration).model.program.identity })
            }
            thread.stackSize = 448 * 1024
            thread.start()
        }
        #expect(identity == (try ModelSourceCompiler.parseForExpansion(declaration).model.program.identity))
    }

    static func nestedSourceDeclaration() throws -> StructDeclSyntax {
        let update = (0..<12).reduce("count") { expression, _ in "(\(expression) + 1)" }
        let source = Parser.parse(source: """
        struct NestedSource {
            private(set) var count: Int = 0
            @TLAName("nestedSource") @Process
            private static func run() async throws { try await advance() }
            @Step private mutating func advance() { count = \(update) }
        }
        """)
        #expect(!source.hasError)
        return try #require(source.statements.first?.item.as(StructDeclSyntax.self))
    }
}
