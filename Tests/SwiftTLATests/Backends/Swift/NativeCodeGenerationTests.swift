import SwiftTLACompilerSupport
import SwiftTLAExport
import enum SwiftTLAGateCore.Gate
import enum SwiftTLAGateCore.GateRule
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
        // A file with a model imports only SwiftTLA, so the app that removes it is a file of its own.
        let model = """
        import SwiftTLA
        import SwiftTLAMacros
        @TLAModel struct Counter {
            private(set) var count = 0

            @Action mutating func tick() { count += 1 }
        }
        """
        let app = """
        import Foundation
        import SwiftTLA
        @main struct App {
            static func main() throws {
                try FileManager.default.removeItem(atPath: #filePath.replacingOccurrences(of: "App.swift", with: "Counter.swift"))
                var machine = try Counter(configuredWith: .init())
                try machine.step(.tick)
                print(machine.count)
            }
        }
        """
        let client = try runExternalGeneratedConsumer(files: [("Counter.swift", model), ("App.swift", app)])
        try #require(client.status == 0, "\(client.output)")
        #expect(client.output.trimmingCharacters(in: .whitespacesAndNewlines) == "1")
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

    @Test("Models without actions omit unreachable dispatch methods")
    func actionlessModelsOmitDispatch() throws {
        let source = Parser.parse(source: """
        struct StateOnly {
            private(set) var count: Int = 0
        }
        """)
        let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let model = try ModelSourceCompiler.parseForExpansion(declaration).model
        let emitter = SwiftEmitter(model: model)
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
            private(set) var count: Int = 0
            @Action mutating func advance() throws {
                try #when(count < 3)
                count += 1
            }
        }
        """)
        let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let model = try ModelSourceCompiler.parseForExpansion(declaration).model
        let emitter = SwiftEmitter(model: model)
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
            struct Right: Hashable, Sendable, FormalCollectionElement {
                let count: Int
            }
            enum Foreign: CaseIterable {
                case outside
            }
            typealias Value = OneOf<Left, Right>
            private(set) var value: Value = OneOf<Left, Right>.first(Left.left)
            @Action mutating func advance() {
                value = OneOf<Left, Right>.second(Right(count: 1))
            }
        }
        """)
        let declaration = try #require(source.statements.first?.item.as(StructDeclSyntax.self))
        let model = try ModelSourceCompiler.parseForExpansion(declaration).model
        let emitter = SwiftEmitter(model: model)
        let generated = try emitter.machineMembers().map(\.description).joined(separator: "\n")
        // Startup uses the authored initializer. Restoring that same field must decode both declared alternatives.
        #expect(generated.contains("let _model = NativeUnion()"))
        #expect(generated.contains("SwiftTLA._appendNativeOutcome(&result, _model)"))
        let restore = try #require(generated.split(separator: "\n").first { $0.contains("guard let _decoded0 = _saved._restoringField(") })
        // The field decodes as the declared union of both alternatives, however the emitter qualifies their names.
        #expect(restore.contains("OneOf<") && restore.contains("Left") && restore.contains("Right>.self) else { return nil }"),
            "\(restore)")
        #expect(generated.contains("return try Self(validating: Self(_swiftTLAFields: (), value: _decoded0))"))
        #expect(!generated.contains("case member_outside"))
        #expect(!generated.contains("public let value: _ModelValue"))
        #expect(!Parser.parse(source: "struct Expansion {\n\(generated)\n}").hasError)
    }

    @Test("A union of two plain enums is refused where it is written: one enum says the same")
    func unionOfPlainEnumsIsRefused() throws {
        let source = """
        @TLAModel struct PlainUnion {
            enum Left: CaseIterable { case left }
            enum Right: CaseIterable { case right }
            private(set) var value: OneOf<Left, Right> = OneOf<Left, Right>.first(Left.left)
            @Action mutating func advance() { value = OneOf<Left, Right>.second(Right.right) }
        }
        """
        #expect(try gateRefusals(in: source).first == GateRefusal(.unionAlternatives, line: 4))
        #expect(throws: SourceParseDiagnostic.self) { try CompiledModel(source: source, declarationNamed: "PlainUnion") }
    }
}

extension NativeCodeGenerationTests {
    @Test("Nested source updates preserve scoped variables through parentheses")
    func nestedSourceUpdates() throws {
        let declaration = try Self.nestedSourceDeclaration()
        _ = try ModelSourceCompiler.parseForExpansion(declaration).model
        #expect(Gate.check(declaration: declaration).model?.actions.contains { $0.name.swift == "advance" } == true)
    }

    /// A Darwin secondary thread, a Swift Testing worker among them, has a 512 KB stack. In a debug build the
    /// compiler's frames for this model once took about 515 KB, and the test process died of a stack overflow on
    /// the Mac. It now takes about 300 KB on Linux. The limit here is 448 KB: on Linux a 512 KB thread still ran
    /// the old compiler, a 448 KB one did not.
    @Test("A model with nested source updates compiles on a thread with a 448 KB stack")
    func nestedSourceUpdatesFitASecondaryThreadStack() async throws {
        let declaration = try Self.nestedSourceDeclaration()
        let compiled = try await withCheckedThrowingContinuation { continuation in
            let thread = Thread {
                continuation.resume(with: Result { try ModelSourceCompiler.parseForExpansion(declaration).model })
            }
            thread.stackSize = 448 * 1024
            thread.start()
        }
        let fresh = try ModelSourceCompiler.parseForExpansion(declaration).model
        #expect(try generatedIdentity(in: generatedMemberSource(for: compiled)) == generatedIdentity(in: generatedMemberSource(for: fresh)))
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
