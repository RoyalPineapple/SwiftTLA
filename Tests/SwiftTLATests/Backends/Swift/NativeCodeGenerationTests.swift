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
                var machine = try Counter(configuredWith: .init())
                try machine.step(.tick)
                print(machine.count)
            }
        }
        """)
        try #require(client.status == 0, "\(client.output)")
        #expect(client.output.trimmingCharacters(in: .whitespacesAndNewlines) == "1")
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

    @Test("Record construction and access retain keys across execution and TLA rendering", arguments: [
        ("z", true), ("IF", true), ("WF_", true), ("_", true),
        ("WF_z", false), ("SF_z", false), ("_1", false)
    ])
    func recordFieldNames(field: String, bareField: Bool) throws {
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
        let members = try emitter.machineMembers()
        let generated = members.map(\.description).joined(separator: "\n")
        #expect(generated.contains("func actionCandidates() throws -> [Action] { [] }"))
        #expect(generated.contains("func enabledActions() throws -> [Action] { [] }"))
        #expect(!generated.contains("func isEnabled("))
        let visits = members.compactMap { $0.as(FunctionDeclSyntax.self) }.filter { $0.name.text == "visitOutcomes" }
        try #require(visits.count == 1)
        #expect(visits[0].signature.parameterClause.parameters.map { $0.firstName.text } == ["for", "resuming", "_"])
        #expect(visits[0].body?.statements.isEmpty == true)
        #expect(!generated.contains("func successors("))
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
        let exportMethods: Set<String> = ["formalProjection", "formalCall", "_formalCall", "_visitView", "_viewProjection",
                                          "_interactionProjection", "_interactionCall", "__swifttlaInteractionProjection", "_systemFormalCall"]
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
        // Startup uses the authored initializer. Restoring that same field must decode both declared alternatives.
        #expect(generated.contains("let _model = NativeUnion()"))
        #expect(generated.contains("SwiftTLA._appendNativeOutcome(&result, _model)"))
        #expect(generated.contains("guard let _decoded0 = _saved._restoringField("
            + "SwiftTLA._nativeFormalProjectionToken(Self.__swifttlaFormalProjectionTokens, at: 0), "
            + "as: OneOf<Left, Right>.self) else { return nil }"))
        #expect(generated.contains("return try Self(validating: Self(_swiftTLAFields: (), value: _decoded0))"))
        #expect(!generated.contains("case member_outside"))
        #expect(!generated.contains("public let value: _ModelValue"))
        #expect(!Parser.parse(source: "struct Expansion {\n\(generated)\n}").hasError)
    }
}

extension NativeCodeGenerationTests {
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
